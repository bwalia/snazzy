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

    /// Forgets the key on this Mac only (see `disconnect` to stop it in WSL CRM too).
    public func delete() throws {
        try secrets.deleteSecret(for: Self.account)
    }

    public enum Disconnected: Equatable, Sendable {
        /// WSL CRM stopped the key and this Mac forgot it.
        case stopped
        /// WSL CRM no longer knew the key (removed there, or run out); this Mac forgot it.
        case alreadyStopped
        /// This Mac forgot the key, but WSL CRM couldn't be told: the words say what to do.
        case forgottenHereOnly(String)
    }

    /// Disconnect: asks WSL CRM to stop this Mac's key, then forgets it here
    /// whatever the answer (no internet, the key already gone). Throws only if
    /// the Keychain can't forget it.
    public func disconnect(session: URLSession = .shared) async throws -> Disconnected {
        guard let connection = try load() else {
            try delete()
            return .alreadyStopped
        }
        var outcome = Disconnected.stopped
        do {
            try await CRMClient(connection: connection, session: session).disconnect()
        } catch let error as CRMError where error.kind == .signedOut {
            outcome = .alreadyStopped
        } catch {
            outcome = .forgottenHereOnly("Snazzy Pro forgot the key on this Mac, but WSL CRM couldn't be told to stop it. To stop it there too, remove “Snazzy Pro” in WSL CRM: Settings → Connected apps.")
        }
        try delete()
        return outcome
    }
}
