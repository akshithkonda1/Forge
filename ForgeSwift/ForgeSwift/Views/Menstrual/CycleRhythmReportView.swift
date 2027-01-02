import SwiftUI
import UIKit
import ForgeCore

/// 3 / 6 / 12-month clinician pack — templated on-device from Apple Cycle Tracking.
struct CycleRhythmReportView: View {
    @ObservedObject var cycleStore: MenstrualHealthStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var window: CycleRhythmReport.Window = .twelve
    @State private var isRefreshing = false
    @State private var pdfURL: URL?
    /// The summary PDF could not be written. Shown instead of a vanished Share button.
    @State private var pdfFailed = false
    @State private var linkBusy = false
    @State private var linkURL: URL?
    @State private var linkError: String?
    @State private var linkExpires: String?
    @State private var showFullReport = false
    @State private var showMove = false
    @State private var movePassphrase = ""
    @State private var moveFile: URL?
    @State private var moveError: String?

    private static let monthParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }()

    private static let monthTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return formatter
    }()

    private var months: [CycleMonthlyDigest] {
        cycleStore.loadRecentMonthlyDigests(windowMonths: window.rawValue)
    }

    private var report: String {
        cycleStore.clinicianRhythmReportText(windowMonths: window.rawValue)
    }

    private var windowOptions: [ForgeSegmentOption<CycleRhythmReport.Window>] {
        CycleRhythmReport.Window.allCases.map { w in
            ForgeSegmentOption(value: w, title: w.label)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                ForgeScreenStack(top: FDS.Spacing.lg) {
                    header

                    ForgeSegmentedControl(windowOptions, selection: $window, accent: .vitality)

                    summaryHero

                    moveChartCard

                    actionButtons

                    if months.isEmpty {
                        ForgeEmptyStateCard(
                            icon: "calendar.badge.clock",
                            title: "Your pack builds itself",
                            message: "Keep logging. Each day writes to Apple Health. After a few cycles this becomes a 3, 6, or 12-month evidence pack.",
                            accent: .vitality
                        )
                    } else {
                        monthsCard
                    }

                    reportPreviewCard
                }
            }
            .forgeScreenBackground(accent: .ember)
            .navigationTitle("Apple Cycle report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { rebuildPDF() }
            .sheet(isPresented: $showMove, onDismiss: discardMoveFile) { moveSheet }
            .onChange(of: window) { _, _ in rebuildPDF() }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Header and hero

    private var header: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm) {
                Text("Rhythm report")
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ForgeVibeChip(label: "Apple Cycle", energy: Color.vitality)
            }
            Text("Forge reads what it already wrote to Apple Cycle Tracking, then fills this template on your iPhone. Share the PDF via Mail, Files, or MyChart. A temporary private link is optional and expires in a day — ciphertext only, key in the URL fragment, nothing stored in a Forge database.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Rhythm report")
        .accessibilityValue("Forge reads Apple Cycle Tracking on this iPhone. Temporary private links are ciphertext only; the key stays in the URL fragment.")
    }

    private var moveChartCard: some View {
        Button {
            showMove = true
        } label: {
            ForgeListRow(
                icon: "iphone.and.arrow.forward",
                iconColor: .vitality,
                title: "Move to another iPhone",
                subtitle: "Encrypted chart file locked with a passphrase",
                showChevron: true
            )
            .forgeContentCard(tint: .vitality, padding: ForgeLayout.compactCardPadding)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Opens encrypted iPhone-to-iPhone chart transfer")
    }

    private var moveSheet: some View {
        let trimmedCount = movePassphrase.trimmingCharacters(in: .whitespacesAndNewlines).count
        let meetsLength = trimmedCount >= CycleVaultTransfer.minimumPassphraseLength
        return NavigationStack {
            ScrollView {
                ForgeScreenStack(top: FDS.Spacing.lg) {
                    Text(CycleHandoffCopy.moveChart)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()

                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        HStack {
                            Text("PASSPHRASE")
                                .forgeSectionLabel(tint: .vitality)
                            Spacer()
                            Text("\(trimmedCount)/\(CycleVaultTransfer.minimumPassphraseLength)+ chars")
                                .font(HomeType.micro)
                                .monospacedDigit()
                                .foregroundStyle(meetsLength ? Color.vitality : Color.textTertiary)
                        }
                        SecureField("A passphrase you'll remember", text: $movePassphrase)
                            .textFieldStyle(.plain)
                            .font(HomeType.body)
                            .foregroundStyle(Color.textPrimary)
                            .frame(minHeight: ForgeUX.minTap)
                            .padding(.horizontal, FDS.Spacing.md)
                            .forgeWell(padding: 0)
                            .accessibilityLabel("Transfer passphrase")
                    }

                    if let moveError {
                        ForgeToast(
                            title: "Check passphrase",
                            message: moveError,
                            energy: .alert,
                            icon: "exclamationmark.triangle.fill"
                        )
                    }

                    if moveFile != nil {
                        ForgePrimaryButton(
                            title: "Share the locked file",
                            icon: "square.and.arrow.up",
                            accent: .ember
                        ) {
                            shareMoveFile()
                        }
                    } else {
                        ForgePrimaryButton(
                            title: "Lock it with this passphrase",
                            icon: "lock.fill",
                            accent: .ember
                        ) {
                            prepareMoveFile()
                        }
                        .disabled(!meetsLength)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .forgeScreenBackground(accent: .vitality)
            .navigationTitle("Another iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showMove = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func prepareMoveFile() {
        moveError = nil
        if let existing = moveFile {
            CycleVaultTransfer.removeTransferFile(at: existing)
        }
        moveFile = nil
        do {
            let boxed = try CycleVaultTransfer.wrapChart(
                try cycleStore.cycleVault.readLive(),
                passphrase: movePassphrase
            )
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("forge-cycle-transfer.bin")
            if FileManager.default.fileExists(atPath: url.path) {
                CycleVaultTransfer.removeTransferFile(at: url)
            }
            try CycleVaultTransfer.writeTransferFile(boxed, to: url)
            moveFile = url
        } catch {
            moveError = "That passphrase needs at least \(CycleVaultTransfer.minimumPassphraseLength) characters, and the chart has to be on this iPhone."
        }
    }

    private func shareMoveFile() {
        guard let url = moveFile else { return }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let root = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
                ?? scene?.windows.first?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController {
            presenter = next
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
        }
        activity.completionWithItemsHandler = { _, _, _, _ in
            DispatchQueue.main.async {
                CycleVaultTransfer.removeTransferFile(at: url)
                if self.moveFile == url {
                    self.moveFile = nil
                }
            }
        }
        presenter.present(activity, animated: true)
    }

    private func discardMoveFile() {
        guard let url = moveFile else { return }
        CycleVaultTransfer.removeTransferFile(at: url)
        moveFile = nil
    }

    private var summaryHero: some View {
        let snap = cycleStore.snapshot
        return VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            ForgeStatGrid(columns: 3) {
                ForgeStatTile(
                    label: "Cycle",
                    value: "\(snap.cycleLengthMedian.forgeRoundedInt)",
                    unit: "d",
                    energy: Color.ember
                )
                ForgeStatTile(
                    label: "Period",
                    value: "\(snap.periodLengthMedian.forgeRoundedInt)",
                    unit: "d",
                    energy: Color.alert
                )
                if let mae = cycleStore.accuracyReport.maeDays {
                    ForgeStatTile(
                        label: "Accuracy",
                        value: String(format: "±%.1f", mae),
                        unit: "d",
                        energy: Color.vitality
                    )
                }
            }

            if snap.recentCycleLengths.count >= 2 {
                Text(CycleVoice.lengthBand(snap.recentCycleLengths))
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            if let pdfURL {
                ShareLink(item: pdfURL) {
                    ReportActionLabel(
                        title: "Share PDF with my clinician",
                        icon: "square.and.arrow.up",
                        style: .primary
                    )
                }
                .buttonStyle(ForgePressStyle())
                .accessibilityHint("Opens the system share sheet with a PDF. You choose Mail, Files, MyChart, or AirDrop.")
            } else if pdfFailed {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    Text("Couldn’t build the PDF on this iPhone.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    ForgeSecondaryButton(title: "Try again", icon: "arrow.clockwise", accent: .vitality) {
                        rebuildPDF()
                    }
                }
            }
        }
        .forgeContentCard()
        .privacySensitive()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rhythm report summary")
    }

    // MARK: Actions

    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
            ForgeSecondaryButton(
                title: isRefreshing ? "Reading Apple Cycle…" : "Refresh from Apple Cycle",
                icon: "arrow.triangle.2.circlepath",
                accent: .vitality,
                isLoading: isRefreshing
            ) {
                isRefreshing = true
                Task {
                    _ = await cycleStore.refreshClinicianReportFromAppleHealth(windowMonths: window.rawValue)
                    rebuildPDF()
                    isRefreshing = false
                }
            }

            ForgeSecondaryButton(
                title: linkBusy ? "Minting a 24-hour link…" : "Temporary private link (24h)",
                icon: "link",
                accent: .vitality,
                isLoading: linkBusy
            ) {
                Task { await mintTemporaryLink() }
            }
            .disabled(pdfURL == nil)

            if let linkURL {
                ShareLink(item: linkURL) {
                    ReportActionLabel(
                        title: "Share expiring link",
                        icon: "square.and.arrow.up",
                        style: .secondary
                    )
                }
                .buttonStyle(ForgePressStyle())
                if let linkExpires {
                    Text("Expires \(linkExpires). Ciphertext only — key stays in the URL fragment. Not stored on Forge servers.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
            }
            if let linkError {
                Text(linkError)
                    .font(HomeType.body)
                    .foregroundStyle(Color.ember)
                    .forgeWrapping()
            }
        }
    }

    // MARK: Months

    private var monthsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("MONTHS IN THIS PACK", meta: "\(months.count)")
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForEach(months) { month in
                    monthRow(month)
                }
            }
        }
        .forgeContentCard(tint: .vitality)
        .privacySensitive()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Months in this pack")
    }

    private func monthRow(_ month: CycleMonthlyDigest) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
            HStack(alignment: .firstTextBaseline) {
                Text(monthTitle(month.monthKey))
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: FDS.Spacing.sm)
                if let cyc = month.medianCycleDays {
                    Text(String(format: "~%.0fd cycle", cyc))
                        .font(HomeType.micro)
                        .monospacedDigit()
                        .foregroundStyle(Color.textTertiary)
                }
            }
            ForgeStatGrid(columns: 3) {
                ForgeStatTile(label: "Days logged", value: "\(month.daysLogged)", energy: Color.vitality)
                ForgeStatTile(label: "Bleeding", value: "\(month.bleedingDays)", energy: Color.alert)
                ForgeStatTile(label: "Starts", value: "\(month.cycleStarts)", energy: Color.ember)
                if let avgPain = month.averagePain {
                    ForgeStatTile(label: "Avg pain", value: String(format: "%.1f", avgPain), unit: "/10", energy: Color.steel)
                }
            }
        }
    }

    /// "2026-09" reads as a month name; an unparseable key is shown as-is.
    private func monthTitle(_ key: String) -> String {
        guard let date = Self.monthParser.date(from: key) else { return key }
        return Self.monthTitleFormatter.string(from: date)
    }

    // MARK: Report text

    private var reportPreviewCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("REPORT PREVIEW", meta: window.label)
            Text(report)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .textSelection(.enabled)
                .lineLimit(showFullReport ? nil : 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()

            ForgeTextLink(title: "Preview full report text", accent: .ember, expanded: showFullReport) {
                withAnimation(reduceMotion ? nil : ForgeMotion.smooth) {
                    showFullReport.toggle()
                }
            }
        }
        .forgeContentCard()
        .privacySensitive()
    }

    // MARK: Behavior (unchanged)

    private func rebuildPDF() {
        let dayKey = CycleDayKey.key()
        let title = "FORGE — \(window.rawValue)-MONTH TRACKING SUMMARY"
        let built = try? CycleReportPDF.writeTemporaryPDF(
            windowMonths: window.rawValue,
            dayKey: dayKey,
            title: title,
            body: report
        )
        pdfURL = built
        pdfFailed = built == nil
        linkURL = nil
        linkError = nil
        linkExpires = nil
    }

    private func mintTemporaryLink() async {
        guard let pdfURL, let data = try? Data(contentsOf: pdfURL) else {
            linkError = "Could not build the PDF on this iPhone."
            return
        }
        linkBusy = true
        linkError = nil
        defer { linkBusy = false }
        do {
            let envelope = try CycleReportCrypto.encrypt(data)
            let ticket = try await CycleReportUploadClient.requestTicket(ciphertext: envelope.ciphertext)
            linkURL = try await CycleReportUploadClient.upload(envelope: envelope, ticket: ticket)
            linkExpires = ticket.expiresAt
        } catch is ForgeAPI.Failure {
            linkError = "Share the PDF from this iPhone — a cloud link needs sign-in and is optional."
        } catch {
            linkError = "Share the PDF from this iPhone — a cloud link is optional and wasn’t available."
        }
    }
}

/// Visual label for a `ShareLink`, drawn to match `ForgePrimaryButton` and
/// `ForgeSecondaryButton` (a `ShareLink` has no action closure to hand to them).
private struct ReportActionLabel: View {
    enum Style {
        case primary
        case secondary
    }

    let title: String
    let icon: String
    let style: Style

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
    }

    var body: some View {
        switch style {
        case .primary:
            primaryBody
        case .secondary:
            secondaryBody
        }
    }

    private var primaryBody: some View {
        HStack(spacing: FDS.Spacing.md) {
            Image(systemName: icon)
                .font(ForgeFont.sans(ForgeUX.icon, weight: .semibold, relativeTo: .callout))
                .accessibilityHidden(true)
            Text(title)
                .font(HomeType.cta)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: FDS.Spacing.sm)
            Image(systemName: "chevron.right")
                .font(ForgeFont.sans(FDS.Icon.sm, weight: .bold, relativeTo: .subheadline))
                .accessibilityHidden(true)
        }
        .foregroundColor(.white)
        .padding(.vertical, FDS.Spacing.md)
        .padding(.horizontal, FDS.Spacing.lg)
        .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap + 8, alignment: .leading)
        .background { FDS.Gradient.ember }
        .clipShape(shape)
        .overlay(shape.stroke(Color.white.opacity(0.20), lineWidth: ForgeUX.hairline))
    }

    private var secondaryBody: some View {
        HStack(spacing: FDS.Spacing.sm) {
            Image(systemName: icon)
                .font(ForgeFont.sans(ForgeUX.icon, weight: .semibold, relativeTo: .callout))
                .accessibilityHidden(true)
            Text(title)
                .font(HomeType.label)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color.vitality)
        .frame(maxWidth: .infinity)
        .frame(minHeight: ForgeUX.minTap)
        .padding(.horizontal, FDS.Spacing.lg)
        .background(Color.vitality.opacity(0.12))
        .clipShape(shape)
        .overlay(shape.stroke(Color.vitality.opacity(0.28), lineWidth: ForgeUX.hairline))
    }
}

struct CycleTrainingPrescriptionCard: View {
    let prescription: CycleTrainingPrescription
    var onAskARIA: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("TODAY'S TRAINING")

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(prescription.headline)
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(prescription.volumeLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            ForgeEqualColumnsLayout(
                columns: typeSize.isAccessibilitySize ? 1 : 2,
                spacing: ForgeLayout.tileGap
            ) {
                fact(label: "Intensity", text: prescription.intensityLine)
                fact(label: "Return", text: prescription.returnLine)
            }

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                HStack(spacing: FDS.Spacing.sm) {
                    ARIAIdentityMark(state: .idle, mood: .energized, size: 20, amplitude: 0.22)
                    ForgeTextLink(title: "Ask ARIA to shape this", accent: .ember) {
                        onAskARIA()
                    }
                }
                Text(prescription.disclaimer)
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .ember)
        .privacySensitive()
        .accessibilityElement(children: .contain)
    }

    private func fact(label: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
            Text(label)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .textCase(.uppercase)
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .forgeWell()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }
}
