import Foundation
import ForgeCore

/// A readable, passphrase-locked PDF of the same facts as the encrypted file,
/// for a person to open in any reader, or hand to a doctor or another app.
/// Made on this iPhone and never uploaded.
enum AccountDeparturePDF {
    static let title = "Your Forge health summary"
    static let fileName = "Forge-health-summary.pdf"

    static func write(archive: AccountExportArchive, passphrase: String) throws -> URL {
        let data = CycleReportPDF.render(
            title: title,
            body: AccountExportSummary.readable(archive),
            password: passphrase
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        #if os(iOS) || os(watchOS) || os(tvOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var copy = url
        try? copy.setResourceValues(values)
        return url
    }
}
