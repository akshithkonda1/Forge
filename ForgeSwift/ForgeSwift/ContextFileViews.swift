import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ForgeCore

// MARK: - File document

/// The context file for Apple's Files picker: iCloud Drive, On My iPhone, and
/// Google Drive or Dropbox when their apps are installed and signed in.
struct ContextFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Save, then delete

/// "Save context file, then delete": builds the file, keeps a copy on this
/// iPhone for 30 days, optionally makes a 30-day link and saves to Files,
/// then erases.
struct ContextFileSaveSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case options
        case working
        case ready
    }

    @State private var phase: Phase = .options
    @State private var protectWithPassword = false
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var makeLink = false
    @State private var fileData = Data()
    @State private var fileName = ""
    @State private var link: URL?
    @State private var linkExpires = ""
    @State private var linkError: String?
    @State private var errorText: String?
    @State private var showExporter = false
    @State private var savedToFiles = false
    @State private var copied = false

    private var passwordProblem: String? {
        guard protectWithPassword else { return nil }
        if password.count < 8 { return "Use at least 8 characters." }
        if password != confirmPassword { return "The passwords don't match." }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                switch phase {
                case .options: optionsContent
                case .working: workingContent
                case .ready: readyContent
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.background)
            .navigationTitle("Save context file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(phase == .working)
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: ContextFileDocument(data: fileData),
                contentType: .json,
                defaultFilename: fileName
            ) { result in
                if case .success = result { savedToFiles = true }
            }
        }
        .interactiveDismissDisabled(phase == .working)
        .onAppear { makeLink = ForgeContextLinkClient.canCreateLinks }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var optionsContent: some View {
        Section {
            Text("One file with everything Forge keeps on this iPhone, including a plain-language summary another AI model can read as context. Forge can import it later and pick up where you left off.")
                .font(.footnote)
                .foregroundColor(.textSecondary)
        }
        Section {
            Toggle("Password-protect the file", isOn: $protectWithPassword)
            if protectWithPassword {
                SecureField("Password", text: $password)
                    .textContentType(.newPassword)
                SecureField("Confirm password", text: $confirmPassword)
                    .textContentType(.newPassword)
                if let passwordProblem {
                    Text(passwordProblem).font(.footnote).foregroundColor(.textSecondary)
                }
            }
        } footer: {
            Text(protectWithPassword
                 ? "Only Forge, with this password, can open the file. Forge can't recover a lost password."
                 : "Without a password, anyone who gets the file can read it. It includes health information.")
        }
        Section {
            Toggle("Make a 30-day link", isOn: $makeLink)
                .disabled(!ForgeContextLinkClient.canCreateLinks)
        } footer: {
            Text(ForgeContextLinkClient.canCreateLinks
                 ? "The file is encrypted on this iPhone first. The key is part of the link, so Forge's servers can't read it. The link stops working after 30 days."
                 : "Links need a Forge sign-in. You can still save the file to Files.")
        }
        Section {
            Text("A copy also stays on this iPhone for 30 days so you can import it after the erase. You can delete it sooner in Settings → Context file.")
                .font(.footnote)
                .foregroundColor(.textSecondary)
        }
        Section {
            Button("Save context file") { Task { await save() } }
                .disabled(passwordProblem != nil)
            if let errorText {
                Text(errorText).font(.footnote).foregroundColor(.textSecondary)
            }
        }
    }

    private var workingContent: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text(protectWithPassword ? "Saving and locking your file…" : "Saving your file…")
            }
        }
    }

    @ViewBuilder
    private var readyContent: some View {
        Section {
            Label("Saved on this iPhone for 30 days", systemImage: "checkmark.circle.fill")
        }
        if let link {
            Section {
                Text(link.absoluteString)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(4)
                Button(copied ? "Copied" : "Copy link") {
                    UIPasteboard.general.url = link
                    copied = true
                }
                ShareLink("Share link", item: link)
            } header: {
                Text("30-day link")
            } footer: {
                Text("Works until \(linkExpires). Anyone with the full link can open the file, so send it only to yourself.")
            }
        } else if let linkError {
            Section {
                Text(linkError).font(.footnote).foregroundColor(.textSecondary)
            } header: {
                Text("30-day link")
            }
        }
        Section {
            Button(savedToFiles ? "Saved to Files" : "Save to Files…") { showExporter = true }
        } footer: {
            Text("iCloud Drive, On My iPhone, or Google Drive and Dropbox if their apps are installed.")
        }
        Section {
            Button("Erase now", role: .destructive) {
                ForgeHaptics.play(.warning)
                dismiss()
                store.deleteLocalAccount()
            }
        } footer: {
            Text("Erases everything Forge keeps on this iPhone and signs you out. Forge then asks you to close and reopen it.")
        }
    }

    private func save() async {
        errorText = nil
        phase = .working
        let file = ForgeLocalData.buildContextFile(store: store)
        do {
            var data = try file.encoded()
            let locked = protectWithPassword
            if locked {
                let plain = data
                let secret = password
                data = try await Task.detached(priority: .userInitiated) {
                    try ForgeContextCrypto.lock(plain, password: secret)
                }.value
            }
            try ForgeLocalData.kept.save(data, createdAt: file.createdAt, locked: locked)
            fileData = data
            fileName = ForgeContextFile.suggestedFileName(createdAt: file.createdAt, locked: locked)
            if makeLink && ForgeContextLinkClient.canCreateLinks {
                do {
                    let made = try await ForgeContextLinkClient.createLink(for: data)
                    link = made.link.shareURL
                    linkExpires = Self.displayDate(made.expiresAt)
                } catch {
                    linkError = "The link couldn't be made. Your file is still saved on this iPhone, and you can save it to Files."
                }
            }
            phase = .ready
        } catch {
            errorText = "Forge couldn't save the file. Nothing was erased."
            phase = .options
        }
    }

    static func displayDate(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: iso) else { return iso }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Import

/// Import a context file from the 30-day link, the copy kept on this iPhone,
/// or Files. Import replaces everything on this iPhone; the next launch
/// applies it before anything loads.
struct ContextFileImportSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var initialLink: URL?

    @State private var linkText = ""
    @State private var keptMeta = ForgeLocalData.kept.meta
    @State private var busy = false
    @State private var message: String?
    @State private var showImporter = false
    @State private var lockedData: Data?
    @State private var password = ""
    @State private var opened: ForgeContextFile?
    @State private var confirmReplace = false
    @State private var confirmDeleteKept = false

    var body: some View {
        NavigationStack {
            Form {
                if let opened {
                    openedContent(opened)
                } else if lockedData != nil {
                    passwordContent
                } else {
                    sourcesContent
                }
                if busy {
                    Section { ProgressView() }
                }
                if let message {
                    Section { Text(message).font(.footnote).foregroundColor(.textSecondary) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.background)
            .navigationTitle("Context file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .data]) { result in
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
                Button("Replace and import", role: .destructive) { stage() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Everything Forge keeps on this iPhone now is replaced by the file. Forge then asks you to close and reopen it to finish.")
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
                Text("This removes the context file kept on this iPhone. A link or a file you saved elsewhere isn't affected.")
            }
        }
        .onAppear {
            ForgeLocalData.kept.purgeExpired()
            keptMeta = ForgeLocalData.kept.meta
            if let initialLink {
                linkText = initialLink.absoluteString
                Task { await openLink() }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var sourcesContent: some View {
        Section {
            Text("Importing replaces everything Forge keeps on this iPhone with the file's contents.")
                .font(.footnote)
                .foregroundColor(.textSecondary)
        }
        if let keptMeta {
            Section {
                Button("Import the saved copy") {
                    if let data = ForgeLocalData.kept.load() { receive(data) }
                }
                Button("Delete the saved copy", role: .destructive) { confirmDeleteKept = true }
            } header: {
                Text("Saved on this iPhone")
            } footer: {
                Text("Saved \(keptMeta.createdAt.formatted(date: .abbreviated, time: .shortened)). Removed automatically \(keptMeta.expiresAt.formatted(date: .abbreviated, time: .omitted)).\(keptMeta.locked ? " Password-protected." : "")")
            }
        }
        Section {
            TextField("Paste the 30-day link", text: $linkText, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Open link") { Task { await openLink() } }
                .disabled(linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
        } header: {
            Text("From a link")
        }
        Section {
            Button("Choose a file…") { showImporter = true }
        } header: {
            Text("From Files")
        } footer: {
            Text("iCloud Drive, On My iPhone, Google Drive or Dropbox.")
        }
    }

    @ViewBuilder
    private var passwordContent: some View {
        Section {
            SecureField("Password", text: $password)
                .textContentType(.password)
            Button("Unlock") { unlock() }
                .disabled(password.isEmpty)
        } header: {
            Text("This file is password-protected")
        }
    }

    @ViewBuilder
    private func openedContent(_ file: ForgeContextFile) -> some View {
        Section {
            Text("Saved \(file.createdAt.formatted(date: .abbreviated, time: .shortened)) by Forge \(file.appVersion).")
            Text(file.summary)
                .font(.footnote)
                .foregroundColor(.textSecondary)
                .lineLimit(12)
        } header: {
            Text("Ready to import")
        }
        Section {
            Button("Replace and import…", role: .destructive) { confirmReplace = true }
        }
    }

    private func openLink() async {
        message = nil
        let trimmed = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let link = ForgeContextLink.parse(url, allowedHost: ForgeContextLinkClient.apiHost) else {
            message = "That isn't a complete Forge context link. Paste the whole link, including the part after #."
            return
        }
        busy = true
        defer { busy = false }
        do {
            let data = try await ForgeContextLinkClient.download(link)
            receive(data)
        } catch ForgeContextLinkClient.Failure.expiredOrMissing {
            message = "This link has expired or was removed. Links last 30 days."
        } catch {
            message = "Forge couldn't open that link. Check your connection and try again."
        }
    }

    private func receive(_ data: Data) {
        message = nil
        if ForgeContextCrypto.isLocked(data) {
            lockedData = data
            password = ""
            return
        }
        do {
            opened = try ForgeLocalData.open(data, password: nil)
        } catch ForgeContextCryptoError.unsupportedVersion {
            message = "This file was made by a newer Forge. Update Forge to import it."
        } catch {
            message = "That isn't a Forge context file."
        }
    }

    private func unlock() {
        guard let lockedData else { return }
        let secret = password
        busy = true
        Task {
            defer { busy = false }
            do {
                let plain = try await Task.detached(priority: .userInitiated) {
                    try ForgeContextCrypto.unlock(lockedData, password: secret)
                }.value
                opened = try ForgeContextFile.decode(plain)
                self.lockedData = nil
            } catch ForgeContextCryptoError.wrongPasswordOrDamaged {
                message = "That password didn't open the file."
            } catch {
                message = "That isn't a Forge context file."
            }
        }
    }

    private func stage() {
        guard let opened else { return }
        do {
            try ForgeLocalData.stageImport(opened)
            dismiss()
            store.session.restartNotice = .importStaged
        } catch {
            message = "Forge couldn't prepare the import. Nothing was changed."
        }
    }
}

// MARK: - Close and reopen

/// Shown after an erase, or once an import is staged. Forge holds data in
/// memory in many places; only a fresh launch, which finishes the job before
/// anything loads, guarantees none of it shows or is saved back.
struct ForgeRestartNoticeView: View {
    let notice: ForgeRestartNotice

    var body: some View {
        ZStack {
            Color.background.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: notice == .erased ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundColor(.ember)
                    .accessibilityHidden(true)
                Text(notice == .erased ? "Your data is erased" : "Ready to import")
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(notice == .erased
                     ? "Swipe Forge away in the app switcher, then open it again to start fresh."
                     : "Swipe Forge away in the app switcher, then open it again. Forge finishes the import before anything loads.")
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
