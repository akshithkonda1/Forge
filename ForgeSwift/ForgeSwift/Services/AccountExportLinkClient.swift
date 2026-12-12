import Foundation
import ForgeCore

/// Optional 30-day ciphertext link. The phone already holds the sealed file.
/// When the account service is off, the caller saves that file directly.
@MainActor
enum AccountExportLinkClient {
    struct Ticket: Decodable, Equatable {
        var putUrl: URL
        var getUrl: URL
        var exportId: String
        var expiresAt: String
        var erasesAccountOnDownload: Bool
    }

    struct ConsumeResult: Decodable, Equatable {
        var destroyed: Bool
        var eraseAccount: Bool
        var exportId: String
    }

    static var isConfigured: Bool {
        let url = ForgeAuthClient.shared.config.apiBaseURL
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        guard let host = url.host, !host.isEmpty else { return false }
        return true
    }

    static func request(
        byteLength: Int,
        purpose: AccountExportArchive.Purpose,
        membershipThroughDay: String
    ) async throws -> Ticket {
        guard let base = apiBase else { throw ForgeAPI.Failure.notConfigured }
        var request = URLRequest(url: base.appendingPathComponent("account").appendingPathComponent("export"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "contentType": "application/octet-stream",
            "encrypted": true,
            "byteLength": byteLength,
            "purpose": purpose.rawValue,
            "membershipThroughDay": membershipThroughDay,
        ])
        let (data, _) = try await ForgeAPI.send(request)
        return try JSONDecoder().decode(Ticket.self, from: data)
    }

    static func upload(ticket: Ticket, body: Data) async throws {
        var request = URLRequest(url: ticket.putUrl)
        request.httpMethod = "PUT"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("aws:kms", forHTTPHeaderField: "x-amz-server-side-encryption")
        let (_, response) = try await URLSession.shared.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ForgeAPI.Failure.notConfigured
        }
    }

    static func consume(exportId: String) async throws -> ConsumeResult {
        guard let base = apiBase else { throw ForgeAPI.Failure.notConfigured }
        var request = URLRequest(
            url: base
                .appendingPathComponent("account")
                .appendingPathComponent("export")
                .appendingPathComponent("consume")
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["exportId": exportId])
        let (data, _) = try await ForgeAPI.send(request)
        return try JSONDecoder().decode(ConsumeResult.self, from: data)
    }

    private static var apiBase: URL? {
        guard isConfigured else { return nil }
        return ForgeAuthClient.shared.config.apiBaseURL
    }
}
