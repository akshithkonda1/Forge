import SwiftUI
import ForgeCore

/// The data export surface. One screen, one file, written on this iPhone.
/// Settings and the progress share sheet both open it. There is no hosted
/// privacy-policy link here.
struct DataExportView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var phase: Phase = .preparing

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                ForgeScreenStack(top: FDS.Spacing.sm) {
                    switch phase {
                    case .preparing:
                        statusCard(
                            title: ForgeDataExport.preparingTitle,
                            message: ForgeDataExport.shareLine
                        )
                    case .ready(let document, let url):
                        fileBody(document)
                        shareControl(url: url, fileName: document.fileName)
                    case .failed(let document):
                        if let document {
                            fileBody(document)
                        }
                        statusCard(
                            title: ForgeDataExport.errorTitle,
                            message: ForgeDataExport.errorMessage
                        )
                        ForgeSecondaryButton(title: "Try again", icon: "arrow.clockwise", accent: .ember) {
                            prepare()
                        }
                        .accessibilityHint("Writes the file again")
                    }
                }
            }
            .forgeScreenBackground(accent: .ember)
            .navigationTitle("Your data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Color.ember)
                }
            }
        }
        .task { prepare() }
        .transaction { transaction in
            if reduceMotion {
                transaction.disablesAnimations = true
            }
        }
    }

    @ViewBuilder
    private func fileBody(_ document: ForgeDataExport.Document) -> some View {
        if document.isQuiet {
            ForgeEmptyStateCard(
                icon: "doc.text",
                title: ForgeDataExport.quietTitle,
                message: ForgeDataExport.quietMessage,
                accent: .steel
            )
        }
        inventory(document)
        staysHere
    }

    private func inventory(_ document: ForgeDataExport.Document) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("In this file", tint: .ember)
            Text(document.fileName)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
                .accessibilityLabel("File name \(document.fileName)")
            Text(ForgeDataExport.shareLine)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                ForEach(document.rows) { row in
                    ForgeMetricRow(label: row.label, value: row.value, unit: row.unit, detail: row.detail)
                }
            }
        }
        .forgeContentCard(accent: .ember)
    }

    private var staysHere: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Stays here", tint: .steel)
            Text(ForgeDataExport.promise)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(ForgeDataExport.leftOnPhone, id: \.self) { item in
                    Text(item)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                }
            }
        }
        .forgeContentCard(tint: .steel)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Not in this file. \(ForgeDataExport.leftOnPhone.joined(separator: ", ")). \(ForgeDataExport.promise)")
    }

    private func statusCard(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text(title)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard()
        .accessibilityElement(children: .combine)
    }

    private func shareControl(url: URL, fileName: String) -> some View {
        ShareLink(
            item: url,
            preview: SharePreview(fileName, icon: Image(systemName: "doc.text"))
        ) {
            shareLabel
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share file, JSON, on this iPhone")
        .accessibilityHint("Opens the share sheet with your JSON file")
        .simultaneousGesture(TapGesture().onEnded {
            ForgeHaptics.play(.press)
        })
    }

    /// Same fill as the screen's one primary action. ShareLink owns the tap.
    private var shareLabel: some View {
        HStack(spacing: FDS.Spacing.md) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: ForgeUX.icon, weight: .semibold))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Share file")
                    .font(HomeType.cta)
                    .lineLimit(1)
                    .minimumScaleFactor(ForgeLayout.labelMinScale)
                Text("JSON, on this iPhone")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(2)
            }
            Spacer(minLength: FDS.Spacing.sm)
            Image(systemName: "chevron.right")
                .font(.system(size: FDS.Icon.sm, weight: .bold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color.white)
        .padding(.vertical, FDS.Spacing.md)
        .padding(.horizontal, FDS.Spacing.lg)
        .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap + 8, alignment: .leading)
        .background { FDS.Gradient.ember }
        .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
    }

    private func prepare() {
        let snapshot = store.dataExportSnapshot()
        let next: Phase
        switch ForgeDataExport.document(from: snapshot) {
        case .failure:
            next = .failed(nil)
        case .success(let document):
            switch ForgeDataExport.write(document, to: FileManager.default.temporaryDirectory) {
            case .success(let url):
                next = .ready(document, url)
            case .failure:
                next = .failed(document)
            }
        }
        if reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { phase = next }
        } else {
            phase = next
        }
    }
}

private enum Phase {
    case preparing
    case ready(ForgeDataExport.Document, URL)
    case failed(ForgeDataExport.Document?)
}
