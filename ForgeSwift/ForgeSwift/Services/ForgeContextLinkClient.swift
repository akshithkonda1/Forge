import Foundation
import ForgeCore

/// The 30-day context link.
///
/// The context file is AES-GCM sealed on this iPhone with a random key, the
/// same scheme as the Cycle report link. Forge's backend mints an upload slot
/// for ciphertext only and serves it back for 30 days. The key travels only
/// in the link's fragment (`#k=…&n=…`), which never reaches a server, so
/// Forge can't read the file. Creating a link needs a Forge sign-in;
/// opening one doesn't.
@MainActor
enum ForgeContextLinkClient {
    struct Ticket: Decodable, Equatable {
        var id: String
        var putUrl: URL
        var linkUrl: URL
        var expiresAt: String
    }

    enum Failure: Error, Equatable {
        case notSignedIn
        case uploadFailed(Int)
        case expiredOrMissing
        case downloadFailed(Int)
    }

    static var canCreateLinks: Bool {
        apiBase != nil && ForgeAuthClient.shared.session != nil
    }

    /// The API host a link must point at before the app will open it.
    static var apiHost: String? { apiBase?.host?.lowercased() }

    /// Encrypts `contents`, uploads the ciphertext and returns the link to share.
    static func createLink(for contents: Data) async throws -> (link: ForgeContextLink, expiresAt: String) {
        guard let base = apiBase, ForgeAuthClient.shared.session != nil else { throw Failure.notSignedIn }
        let envelope = try CycleReportCrypto.encrypt(contents)

        var request = URLRequest(url: base.appendingPathComponent("context/link-upload"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "contentType": CycleReportCrypto.contentType,
            "encrypted": true,
            "byteLength": envelope.ciphertext.count,
        ])
        let (data, _) = try await ForgeAPI.send(request)
        let ticket = try JSONDecoder().decode(Ticket.self, from: data)

        var put = URLRequest(url: ticket.putUrl)
        put.httpMethod = "PUT"
        put.setValue(CycleReportCrypto.contentType, forHTTPHeaderField: "Content-Type")
        put.httpBody = envelope.ciphertext
        let (_, response) = try await URLSession.shared.data(for: put)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(status) else { throw Failure.uploadFailed(status) }

        let link = ForgeContextLink(
            id: ticket.id,
            keyHex: envelope.keyHex,
            nonceHex: envelope.nonceHex,
            pageURL: ticket.linkUrl
        )
        return (link, ticket.expiresAt)
    }

    /// Downloads and decrypts the file behind a link.
    static func download(_ link: ForgeContextLink) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: link.fileURL)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        if status == 404 || status == 410 { throw Failure.expiredOrMissing }
        guard (200..<300).contains(status) else { throw Failure.downloadFailed(status) }
        return try CycleReportCrypto.decrypt(CycleReportEnvelope(
            ciphertext: data,
            keyHex: link.keyHex,
            nonceHex: link.nonceHex
        ))
    }

    private static var apiBase: URL? {
        if let saved = UserDefaults.standard.string(forKey: "forge.api.baseURL"),
           let url = URL(string: saved), !saved.isEmpty {
            return url
        }
        let url = ForgeAuthClient.shared.config.apiBaseURL
        return url.host == nil ? nil : url
    }
}
