import Foundation

/// How Snazzy Pro is connected to WSL CRM: a one-time code the person makes in
/// WSL CRM (Settings → Connected apps), as the link WSL CRM shows
/// (`snazzypro://connect?server=<API address>&code=K7QM-4XPA`) or typed in with
/// the server's address. The code is swapped once for an app key.
public struct CRMConnectLink: Equatable, Sendable {
    /// WSL CRM's API address. https, except on this Mac (testing).
    public var server: URL
    /// The code without its dash, upper case: `K7QM4XPA`.
    public var code: String

    /// The letters a code is made of (no 0/O, 1/I/L), the same as the server's.
    public static let alphabet = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    public static let codeLength = 8

    public init?(server: URL, code: String) {
        guard let server = Self.serverURL(server.absoluteString), let code = Self.normalise(code) else { return nil }
        self.server = server
        self.code = code
    }

    /// A pasted or opened `snazzypro://connect?server=…&code=…` link.
    public init?(link text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "snazzypro", url.host()?.lowercased() == "connect"
        else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let server = items.first(where: { $0.name == "server" })?.value.flatMap(Self.serverURL),
              let code = items.first(where: { $0.name == "code" })?.value.flatMap(Self.normalise) else { return nil }
        self.server = server
        self.code = code
    }

    /// A code typed in with the server's address ("crm.example.com" is read as https).
    public init?(server text: String, code: String) {
        guard let server = Self.serverURL(text), let code = Self.normalise(code) else { return nil }
        self.server = server
        self.code = code
    }

    /// The code as people see it: `K7QM-4XPA`.
    public var displayCode: String { String(code.prefix(4)) + "-" + String(code.dropFirst(4)) }

    /// "k7qm-4xpa", "K7QM 4XPA" → "K7QM4XPA"; nil unless it is 8 of the code's letters.
    public static func normalise(_ code: String) -> String? {
        guard code.count <= 40 else { return nil }
        let c = code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard c.count == codeLength, c.allSatisfy(alphabet.contains) else { return nil }
        return c
    }

    /// The server's address, cleaned: https only (http just for this Mac), no
    /// password, query or fragment, no trailing slash. nil when unusable.
    public static func serverURL(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        if !t.contains("://") { t = "https://" + t }
        guard var parts = URLComponents(string: t), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        // Notes travel encrypted: https, except to this Mac (testing).
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        guard parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = scheme
        parts.query = nil
        parts.fragment = nil
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.url
    }
}
