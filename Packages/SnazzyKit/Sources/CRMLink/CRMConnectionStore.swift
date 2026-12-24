import Foundation
import SnazzyCore

/// Where this Mac keeps its WSL CRM connection: one Keychain item (through the
/// `SecretStore` seam, so tests use memory), holding the server, the workspace
/// and the key. Never UserDefaults or a file.
public struct CRMConnectionStore: Sendable {
    public static let account = "wslcrm.connection"
    let secrets: any SecretStore

    public init(secrets: any SecretStore) {
        self.secrets = secrets
    }

    /// The saved connection; nil when there is none (or it can't be read).
    public func load() throws -> CRMConnection? {
        guard let text = try secrets.secret(for: Self.account), !text.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CRMConnection.self, from: Data(text.utf8))
    }

    public func save(_ connection: CRMConnection) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try secrets.setSecret(String(decoding: try encoder.encode(connection), as: UTF8.self), for: Self.account)
    }

    /// Forgets the key on this Mac. (It keeps working on the server until it is
    /// removed in WSL CRM: Settings → Connected apps, or runs out.)
    public func delete() throws {
        try secrets.deleteSecret(for: Self.account)
    }
}
