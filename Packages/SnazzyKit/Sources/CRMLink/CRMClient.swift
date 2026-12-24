import Foundation

/// This Mac's connection to a WSL CRM workspace: kept as one Keychain item
/// (`CRMConnectionStore`), never in UserDefaults or files.
public struct CRMConnection: Codable, Sendable, Equatable {
    public struct Workspace: Codable, Sendable, Equatable {
        public var uuid: String
        public var name: String
        public var slug: String?

        public init(uuid: String, name: String, slug: String? = nil) {
            self.uuid = uuid
            self.name = name
            self.slug = slug
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            slug = try? c.decodeIfPresent(String.self, forKey: .slug)
        }
    }

    public struct Person: Codable, Sendable, Equatable {
        public var name: String
        public var email: String

        public init(name: String, email: String) {
            self.name = name
            self.email = email
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? ""
        }
    }

    public var server: URL
    /// The app key (`opsk_…`). Reaches only listing meetings, sending notes and reading a note.
    public var token: String
    public var workspace: Workspace
    public var person: Person
    /// When the key stops working (about a year), as the server wrote it.
    public var expiresAt: String?
    public var connectedAt: Date

    public init(server: URL, token: String, workspace: Workspace, person: Person, expiresAt: String? = nil,
                connectedAt: Date = Date()) {
        self.server = server
        self.token = token
        self.workspace = workspace
        self.person = person
        self.expiresAt = expiresAt
        self.connectedAt = connectedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        server = try c.decode(URL.self, forKey: .server)
        token = try c.decode(String.self, forKey: .token)
        workspace = try c.decode(Workspace.self, forKey: .workspace)
        person = (try? c.decodeIfPresent(Person.self, forKey: .person)) ?? Person(name: "", email: "")
        expiresAt = try? c.decodeIfPresent(String.self, forKey: .expiresAt)
        connectedAt = (try? c.decodeIfPresent(Date.self, forKey: .connectedAt)) ?? Date()
    }

    /// "crm.example.com" (with the port when there is one).
    public var serverName: String {
        guard let host = server.host() else { return server.absoluteString }
        return server.port.map { "\(host):\($0)" } ?? host
    }

    /// "Sam Lee (sam@example.com)", or whichever of the two is known.
    public var personLabel: String {
        switch (person.name.isEmpty, person.email.isEmpty) {
        case (false, false): "\(person.name) (\(person.email))"
        case (false, true): person.name
        case (true, false): person.email
        case (true, true): "you"
        }
    }

    public var expiryDate: Date? { CRMDate.parse(expiresAt) }
}

/// A meeting in WSL CRM, as the meetings list returns it.
public struct CRMMeeting: Decodable, Sendable, Equatable, Identifiable {
    public struct Lead: Decodable, Sendable, Equatable {
        public var uuid: String
        public var name: String
        public var company: String?

        enum CodingKeys: String, CodingKey { case uuid, name, company }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = (try? c.decodeIfPresent(String.self, forKey: .uuid)) ?? ""
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            company = try? c.decodeIfPresent(String.self, forKey: .company)
        }
    }

    public struct Note: Decodable, Sendable, Equatable, Identifiable {
        public var uuid: String
        public var source: String
        public var sourceLabel: String?
        public var summary: String?
        public var nextStep: String?
        public var hasTranscript: Bool
        /// Only when one note is read on its own.
        public var transcript: String?
        public var authorName: String?
        public var updatedAt: String?
        public var durationSeconds: Int?
        public var id: String { uuid }

        enum CodingKeys: String, CodingKey {
            case uuid, source, sourceLabel, summary, nextStep, hasTranscript, transcript, authorName, updatedAt, durationSeconds
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ""
            sourceLabel = try? c.decodeIfPresent(String.self, forKey: .sourceLabel)
            summary = try? c.decodeIfPresent(String.self, forKey: .summary)
            nextStep = try? c.decodeIfPresent(String.self, forKey: .nextStep)
            transcript = try? c.decodeIfPresent(String.self, forKey: .transcript)
            hasTranscript = (try? c.decodeIfPresent(Bool.self, forKey: .hasTranscript)) ?? (transcript?.isEmpty == false)
            authorName = try? c.decodeIfPresent(String.self, forKey: .authorName)
            updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
            durationSeconds = c.flexibleInt(.durationSeconds)
        }
    }

    public var uuid: String
    public var subject: String
    /// planned | completed | cancelled
    public var status: String
    public var startsAt: String?
    public var durationMinutes: Int?
    public var typeLabel: String?
    public var providerLabel: String?
    public var audioOnly: Bool
    public var leadUuid: String?
    public var lead: Lead?
    public var notes: [Note]
    public var id: String { uuid }

    enum CodingKeys: String, CodingKey {
        case uuid, subject, status, startsAt, durationMinutes, typeLabel, providerLabel, audioOnly, leadUuid, lead, notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        subject = (try? c.decodeIfPresent(String.self, forKey: .subject)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "planned"
        startsAt = try? c.decodeIfPresent(String.self, forKey: .startsAt)
        durationMinutes = c.flexibleInt(.durationMinutes)
        typeLabel = try? c.decodeIfPresent(String.self, forKey: .typeLabel)
        providerLabel = try? c.decodeIfPresent(String.self, forKey: .providerLabel)
        audioOnly = (try? c.decodeIfPresent(Bool.self, forKey: .audioOnly)) ?? false
        leadUuid = try? c.decodeIfPresent(String.self, forKey: .leadUuid)
        lead = try? c.decodeIfPresent(Lead.self, forKey: .lead)
        // An empty list can come back as {} from the server's JSON encoder.
        notes = (try? c.decodeIfPresent([Note].self, forKey: .notes)) ?? []
    }

    public var startDate: Date? { CRMDate.parse(startsAt) }
    public var isCancelled: Bool { status == "cancelled" }

    /// "Intro call · Sam Lee (Acme)" for pickers and the assistant.
    public var label: String {
        var who = lead?.name ?? ""
        if let company = lead?.company, !company.isEmpty, company != who { who += who.isEmpty ? company : " (\(company))" }
        let title = subject.isEmpty ? "Meeting" : subject
        return who.isEmpty ? title : "\(title) · \(who)"
    }
}

/// An error in plain words, ready to show. Never carries a status code.
public struct CRMError: LocalizedError, Equatable, Sendable {
    public enum Kind: Sendable, Equatable {
        /// The key was disconnected, revoked or ran out: connect again.
        case signedOut
        case notAllowed
        case notFound
        case cancelled
        case codeWrong
        case codeExpired
        case tooManyTries
        case invalid
        case unreachable
        /// The server failed (try again later).
        case server
        /// An answer that isn't WSL CRM's (a website, an older server).
        case unreadable
    }

    public var kind: Kind
    public var message: String
    public var errorDescription: String? { message }

    public init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }
}

/// Snazzy Pro ↔ WSL CRM with an app key. The key may call only three requests:
/// the person's meetings, notes on a meeting, and reading a note.
public struct CRMClient: Sendable {
    public var connection: CRMConnection
    var session: URLSession

    public enum When: String, Sendable, CaseIterable {
        /// From 3 days ago to tomorrow, newest first.
        case recent
        case today
        case upcoming
    }

    public init(connection: CRMConnection, session: URLSession = .shared) {
        self.connection = connection
        self.session = session
    }

    // MARK: Connecting

    /// Swaps a one-time code for an app key. The code works once, for 10 minutes.
    public static func redeem(_ link: CRMConnectLink, deviceName: String, session: URLSession = .shared,
                              now: Date = Date()) async throws -> CRMConnection {
        struct Redeemed: Decodable {
            var token: String
            var expiresAt: String?
            var workspace: CRMConnection.Workspace
            var person: CRMConnection.Person?
        }
        let r = try redeemRequest(link, deviceName: deviceName)
        let value: Redeemed
        do {
            value = try await call(r, session: session, context: .redeem(server: link.server))
        } catch let error as CRMError where error.kind == .unreadable {
            // A page that isn't WSL CRM's API (a website, a typo in the address).
            throw CRMError(.unreadable, "That address doesn't answer like WSL CRM. Check the server address and try again.")
        }
        guard value.token.hasPrefix("opsk_"), !value.workspace.uuid.isEmpty else {
            throw CRMError(.unreadable, "That address doesn't answer like WSL CRM. Check the server address and try again.")
        }
        return CRMConnection(server: link.server, token: value.token, workspace: value.workspace,
                             person: value.person ?? CRMConnection.Person(name: "", email: ""),
                             expiresAt: value.expiresAt, connectedAt: now)
    }

    /// Stops this Mac's key in WSL CRM (it also leaves the person's Connected apps).
    public func disconnect() async throws {
        struct Done: Decodable { var disconnected: Bool? }
        let _: Done = try await Self.call(disconnectRequest(), session: session, context: .disconnect)
    }

    func disconnectRequest() -> URLRequest {
        var r = authorised(URLRequest(url: connection.server.appendingPathComponent("api/v2/me/app-link")))
        r.httpMethod = "DELETE"
        return r
    }

    static func redeemRequest(_ link: CRMConnectLink, deviceName: String) throws -> URLRequest {
        let name = String(deviceName.filter { !$0.isNewline }.prefix(60))
        return try jsonRequest(link.server.appendingPathComponent("api/v2/public/app-links/redeem"), method: "POST",
                               body: ["code": link.displayCode, "device_name": name.isEmpty ? "a Mac" : name])
    }

    // MARK: Meetings and notes

    /// The person's meetings (`everyone`: the team's too, where they may see them).
    public func meetings(when: When = .recent, everyone: Bool = false, limit: Int = 20) async throws -> [CRMMeeting] {
        try await Self.call(meetingsRequest(when: when, everyone: everyone, limit: limit), session: session, context: .meetings)
    }

    /// Notes on a meeting, from Snazzy. Sending again replaces them, so a retry is safe.
    public func sendNotes(_ notes: MeetingNotes, meeting: String) async throws -> CRMMeeting {
        try await Self.call(notesRequest(notes, meeting: meeting), session: session, context: .notes)
    }

    /// One note with its transcript.
    public func note(meeting: String, note: String) async throws -> CRMMeeting.Note {
        try await Self.call(noteRequest(meeting: meeting, note: note), session: session, context: .notes)
    }

    func meetingsRequest(when: When, everyone: Bool, limit: Int) -> URLRequest {
        var parts = URLComponents(url: connection.server.appendingPathComponent("api/v2/crm/meetings"),
                                  resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "when", value: when.rawValue),
                            URLQueryItem(name: "whose", value: everyone ? "all" : "me"),
                            URLQueryItem(name: "limit", value: String(max(1, min(limit, 50))))]
        return authorised(URLRequest(url: parts.url!))
    }

    func notesRequest(_ notes: MeetingNotes, meeting: String) throws -> URLRequest {
        if let problem = notes.problem { throw CRMError(.invalid, problem) }
        let url = connection.server.appendingPathComponent("api/v2/crm/meetings")
            .appendingPathComponent(try Self.uuid(meeting)).appendingPathComponent("notes")
        return authorised(try Self.jsonRequest(url, method: "PUT", body: notes.body()))
    }

    func noteRequest(meeting: String, note: String) throws -> URLRequest {
        let url = connection.server.appendingPathComponent("api/v2/crm/meetings")
            .appendingPathComponent(try Self.uuid(meeting)).appendingPathComponent("notes")
            .appendingPathComponent(try Self.uuid(note))
        return authorised(URLRequest(url: url))
    }

    // MARK: Plumbing

    func authorised(_ request: URLRequest) -> URLRequest {
        var r = request
        r.timeoutInterval = 60
        r.setValue("Bearer \(connection.token)", forHTTPHeaderField: "Authorization")
        r.setValue(connection.workspace.uuid, forHTTPHeaderField: "X-Namespace-Id")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    static func jsonRequest(_ url: URL, method: String, body: [String: Any]) throws -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 60
        r.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// Ids go into the address, so they must be ids (never "../…").
    static func uuid(_ text: String) throws -> String {
        guard let id = UUID(uuidString: text.trimmingCharacters(in: .whitespaces)) else {
            throw CRMError(.notFound, "That meeting isn't in WSL CRM. Pick one from the list.")
        }
        return id.uuidString.lowercased()
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    struct Envelope<T: Decodable>: Decodable {
        var success: Bool?
        var data: T?
        var error: String?
        var code: String?
    }

    struct Failure: Decodable {
        var success: Bool?
        var error: String?
        var message: String?
        var code: String?
    }

    enum Context: Equatable {
        case redeem(server: URL)
        case meetings
        case notes
        case disconnect
    }

    static func call<T: Decodable>(_ r: URLRequest, session: URLSession, context: Context) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: r)
        } catch {
            throw unreachable(r.url, error: error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) {
            guard let value = try? decoder.decode(Envelope<T>.self, from: data).data else {
                throw CRMError(.unreadable, "WSL CRM sent an answer Snazzy Pro can't read. Try again, or update Snazzy Pro.")
            }
            return value
        }
        throw failure(status: status, body: data, context: context)
    }

    static func unreachable(_ url: URL?, error: Error) -> CRMError {
        let host = url?.host() ?? "the server"
        if (error as? URLError)?.code == .timedOut {
            return CRMError(.unreachable, "WSL CRM at \(host) took too long to answer. Try again in a minute.")
        }
        return CRMError(.unreachable, "Couldn't reach WSL CRM at \(host). Check your internet connection and the server address, then try again.")
    }

    /// The error to show for a refused request. The server's own words are used
    /// when it sent them deliberately (an error with a code); never a status number.
    static func failure(status: Int, body: Data, context: Context) -> CRMError {
        let f = try? decoder.decode(Failure.self, from: body)
        let said = (f?.code != nil ? (f?.error ?? f?.message) : nil)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = said.flatMap { $0.isEmpty ? nil : $0 }
        let redeem: Bool = if case .redeem = context { true } else { false }
        let againLater = "WSL CRM had a problem. Try again in a minute."
        switch status {
        case 401:
            return CRMError(.signedOut, "WSL CRM no longer accepts this Mac (it was disconnected, or its key ran out). Connect again in Settings › WSL CRM.")
        case 403:
            return CRMError(.notAllowed, words ?? (redeem
                ? "Your role in WSL CRM can't connect Snazzy Pro. Ask a workspace admin."
                : "Your role in WSL CRM can't add notes to this meeting. Ask a workspace admin."))
        case 404:
            if redeem {
                return CRMError(.codeWrong, words ?? "That code doesn't work, or the address isn't WSL CRM's server. Check the address, or make a new code in WSL CRM: Settings → Connected apps.")
            }
            return CRMError(.notFound, words ?? "That meeting isn't in WSL CRM any more, or you can't see it. Refresh the list.")
        case 409:
            return CRMError(.cancelled, words ?? "That meeting was cancelled, so it can't take notes. Pick another meeting.")
        case 410:
            return CRMError(.codeExpired, words ?? "That code has run out. Make a new one in WSL CRM: Settings → Connected apps.")
        case 413:
            return CRMError(.invalid, "These notes are too long to send. Shorten the summary or leave out the transcript.")
        case 400, 422:
            return CRMError(.invalid, words ?? "WSL CRM couldn't take these notes. Check the summary and try again.")
        case 429:
            return CRMError(.tooManyTries, words ?? "Too many tries. Wait a few minutes, then try again.")
        default:
            return CRMError(.server, againLater)
        }
    }
}

extension KeyedDecodingContainer {
    /// A whole number sent as a number or as text.
    func flexibleInt(_ key: Key) -> Int? {
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return Int(v) }
        if let v = try? decodeIfPresent(String.self, forKey: key) { return Int(v) ?? Double(v).map { Int($0) } }
        return nil
    }
}

/// The server writes times as ISO 8601 or as Postgres text ("2026-12-24 10:00:00+00").
public enum CRMDate {
    public static func parse(_ text: String?) -> Date? {
        guard var t = text?.trimmingCharacters(in: .whitespaces), t.count >= 19 else { return nil }
        if t.count > 10, t[t.index(t.startIndex, offsetBy: 10)] == " " {
            t.replaceSubrange(t.index(t.startIndex, offsetBy: 10)...t.index(t.startIndex, offsetBy: 10), with: "T")
        }
        // Drop fractions of a second: "…:00.123456+00" → "…:00+00".
        if let dot = t.firstIndex(of: "."), dot > t.index(t.startIndex, offsetBy: 18) {
            let rest = t[t.index(after: dot)...]
            let digits = rest.prefix { $0.isNumber }
            t.removeSubrange(dot..<rest.index(rest.startIndex, offsetBy: digits.count))
        }
        // "+00" or "+0530" → "+00:00" / "+05:30".
        if let sign = t.lastIndex(where: { $0 == "+" || $0 == "-" }), sign > t.index(t.startIndex, offsetBy: 18) {
            let zone = t[t.index(after: sign)...].filter(\.isNumber)
            if zone.count == 2 { t = String(t[...sign]) + zone + ":00" }
            if zone.count == 4 { t = String(t[...sign]) + zone.prefix(2) + ":" + zone.suffix(2) }
        } else if !t.hasSuffix("Z") {
            t += "Z"  // no zone: the server's times are UTC
        }
        return ISO8601DateFormatter().date(from: t)
    }
}
