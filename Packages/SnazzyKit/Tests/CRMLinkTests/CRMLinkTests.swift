import Foundation
import SnazzyCore
import Testing
@testable import CRMLink

/// Answers requests from a table of handlers, one per host, so tests can run in parallel.
final class CRMStub: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data) -> (Int, Data)
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    private static let lock = NSLock()

    static func session(host: String, _ handler: @escaping Handler) -> URLSession {
        lock.withLock { handlers[host] = handler }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CRMStub.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host() ?? ""
        guard let handler = Self.lock.withLock({ Self.handlers[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        let (status, data) = handler(request, body)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
private func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }

private let workspaceID = "6f1c2d3e-4a5b-4c6d-8e9f-0a1b2c3d4e5f"
private let meetingID = "11111111-2222-4333-8444-555555555555"
private let noteID = "99999999-8888-4777-8666-555555555555"

private func connection(_ host: String) -> CRMConnection {
    CRMConnection(server: URL(string: "https://\(host)")!, token: "opsk_test_token",
                  workspace: .init(uuid: workspaceID, name: "Acme Sales", slug: "acme"),
                  person: .init(name: "Sam Lee", email: "sam@example.com"),
                  expiresAt: "2027-12-24 10:00:00+00", connectedAt: Date(timeIntervalSince1970: 1_800_000_000))
}

private func meetingJSON() -> [String: Any] { [
    "uuid": meetingID, "subject": "Intro call", "description": NSNull(), "status": "planned", "outcome": NSNull(),
    "starts_at": "2026-12-24 10:00:00+00", "ends_at": NSNull(), "duration_minutes": 30, "location": NSNull(),
    "meeting_url": "https://zoom.example/j/1", "type": "video", "type_label": "Video call", "lead_uuid": "lead-1",
    "provider": "zoom", "provider_label": "Zoom", "audio_only": false, "can_start": true,
    "invite": ["enabled": true], "notes": [String: Any](),
    "lead": ["uuid": "lead-1", "name": "Sam Lee", "company": "Acme"],
] }

@Suite struct CRMConnectLinkTests {
    @Test func readsTheLinkWSLCRMShows() throws {
        let link = try #require(CRMConnectLink(link: "snazzypro://connect?server=https%3A%2F%2Fcrm.example.com%2F&code=K7QM-4XPA"))
        #expect(link.server.absoluteString == "https://crm.example.com")
        #expect(link.code == "K7QM4XPA")
        #expect(link.displayCode == "K7QM-4XPA")
    }

    @Test func acceptsCodesInAnyCaseWithSpaces() throws {
        #expect(CRMConnectLink.normalise("k7qm 4xpa") == "K7QM4XPA")
        #expect(CRMConnectLink.normalise(" K7QM-4XPA ") == "K7QM4XPA")
        let typed = try #require(CRMConnectLink(server: "crm.example.com", code: "k7qm-4xpa"))
        #expect(typed.server.absoluteString == "https://crm.example.com")
    }

    @Test func refusesCodesWithLettersItNeverUses() {
        #expect(CRMConnectLink.normalise("K7QM-4XP0") == nil)  // zero
        #expect(CRMConnectLink.normalise("K7QM-4XPO") == nil)  // O
        #expect(CRMConnectLink.normalise("K7QM-4XPI") == nil)
        #expect(CRMConnectLink.normalise("K7QM-4XP") == nil)
        #expect(CRMConnectLink.normalise("K7QM-4XPAA") == nil)
        #expect(CRMConnectLink.normalise(String(repeating: "A", count: 50)) == nil)
    }

    @Test func notesOnlyTravelEncryptedExceptToThisMac() {
        #expect(CRMConnectLink.serverURL("http://crm.example.com") == nil)
        #expect(CRMConnectLink.serverURL("ftp://crm.example.com") == nil)
        #expect(CRMConnectLink.serverURL("http://localhost:4010")?.absoluteString == "http://localhost:4010")
        #expect(CRMConnectLink.serverURL("http://127.0.0.1:4010/")?.absoluteString == "http://127.0.0.1:4010")
        #expect(CRMConnectLink.serverURL("https://user:pw@crm.example.com") == nil)
        #expect(CRMConnectLink.serverURL("https://crm.example.com/api/?x=1#top")?.absoluteString == "https://crm.example.com/api")
        #expect(CRMConnectLink.serverURL("crm example.com") == nil)
        #expect(CRMConnectLink.serverURL("") == nil)
    }

    @Test func refusesOtherLinks() {
        #expect(CRMConnectLink(link: "snazzypro://interview?link=https://x.example/i/abc") == nil)
        #expect(CRMConnectLink(link: "snazzypro://connect?server=https%3A%2F%2Fcrm.example.com") == nil)
        #expect(CRMConnectLink(link: "snazzypro://connect?code=K7QM-4XPA") == nil)
        #expect(CRMConnectLink(link: "snazzypro://connect?server=http%3A%2F%2Fcrm.example.com&code=K7QM-4XPA") == nil)
        #expect(CRMConnectLink(link: "https://crm.example.com/connect?code=K7QM-4XPA") == nil)
    }
}

@Suite struct CRMClientTests {
    @Test func redeemsACodeForAKey() async throws {
        let session = CRMStub.session(host: "redeem.test") { r, body in
            #expect(r.httpMethod == "POST")
            #expect(r.url?.path == "/api/v2/public/app-links/redeem")
            #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let sent = object(body)
            #expect(sent["code"] as? String == "K7QM-4XPA")
            #expect(sent["device_name"] as? String == "Sam's MacBook")
            return (200, json(["success": true, "data": [
                "token": "opsk_abc", "expires_at": "2027-12-24 10:00:00+00", "app": "snazzy",
                "workspace": ["uuid": workspaceID, "name": "Acme Sales", "slug": "acme"],
                "person": ["name": "Sam Lee", "email": "sam@example.com"],
            ]]))
        }
        let link = try #require(CRMConnectLink(server: "https://redeem.test", code: "K7QM4XPA"))
        let c = try await CRMClient.redeem(link, deviceName: "Sam's MacBook\n", session: session)
        #expect(c.token == "opsk_abc")
        #expect(c.server.absoluteString == "https://redeem.test")
        #expect(c.workspace == .init(uuid: workspaceID, name: "Acme Sales", slug: "acme"))
        #expect(c.personLabel == "Sam Lee (sam@example.com)")
        #expect(c.serverName == "redeem.test")
        #expect(c.expiryDate == Date(timeIntervalSince1970: 1_829_642_400))
    }

    @Test func redeemErrorsUseTheServersWords() async throws {
        let link = try #require(CRMConnectLink(server: "https://redeem-errors.test", code: "K7QM4XPA"))
        for (status, code, kind) in [(404, "APP_CODE_WRONG", CRMError.Kind.codeWrong), (410, "APP_CODE_EXPIRED", .codeExpired),
                                     (429, "APP_CODE_TRIES", .tooManyTries), (403, "APP_NOT_ALLOWED", .notAllowed)] {
            let session = CRMStub.session(host: "redeem-errors.test") { _, _ in
                (status, json(["success": false, "error": "Words from the server.", "code": code]))
            }
            do {
                _ = try await CRMClient.redeem(link, deviceName: "Mac", session: session)
                Issue.record("expected an error for \(status)")
            } catch let e as CRMError {
                #expect(e.kind == kind)
                #expect(e.message == "Words from the server.")
            }
        }
    }

    @Test func anAddressThatIsntWSLCRMSaysSo() async throws {
        let link = try #require(CRMConnectLink(server: "https://website.test", code: "K7QM4XPA"))
        let page = CRMStub.session(host: "website.test") { _, _ in (200, Data("<html>Hello</html>".utf8)) }
        await #expect(throws: CRMError(.unreadable, "That address doesn't answer like WSL CRM. Check the server address and try again.")) {
            _ = try await CRMClient.redeem(link, deviceName: "Mac", session: page)
        }
        let noKey = CRMStub.session(host: "website.test") { _, _ in
            (200, json(["success": true, "data": ["token": "nope", "workspace": ["uuid": workspaceID, "name": "x"]]]))
        }
        await #expect(throws: CRMError.self) { _ = try await CRMClient.redeem(link, deviceName: "Mac", session: noKey) }
    }

    @Test func listsTheMeetingsWithTheKeyAndWorkspace() async throws {
        let session = CRMStub.session(host: "meetings.test") { r, _ in
            #expect(r.httpMethod == "GET")
            #expect(r.url?.path == "/api/v2/crm/meetings")
            let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(items.first { $0.name == "when" }?.value == "recent")
            #expect(items.first { $0.name == "whose" }?.value == "me")
            #expect(items.first { $0.name == "limit" }?.value == "20")
            #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer opsk_test_token")
            #expect(r.value(forHTTPHeaderField: "X-Namespace-Id") == workspaceID)
            return (200, json(["success": true, "data": [meetingJSON()]]))
        }
        let meetings = try await CRMClient(connection: connection("meetings.test"), session: session).meetings()
        let m = try #require(meetings.first)
        #expect(m.uuid == meetingID)
        #expect(m.subject == "Intro call")
        #expect(m.durationMinutes == 30)
        #expect(m.providerLabel == "Zoom")
        #expect(m.notes.isEmpty)  // {} from the server's JSON encoder
        #expect(m.lead?.company == "Acme")
        #expect(m.label == "Intro call · Sam Lee (Acme)")
        #expect(m.startDate == Date(timeIntervalSince1970: 1_798_106_400))
    }

    @Test func everyoneAndOtherTimesAskForThem() throws {
        let r = CRMClient(connection: connection("x.test")).meetingsRequest(when: .upcoming, everyone: true, limit: 500)
        let q = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(q.map(\.value) == ["upcoming", "all", "50"])
    }

    @Test func sendsNotesAsSnazzy() async throws {
        let session = CRMStub.session(host: "notes.test") { r, body in
            #expect(r.httpMethod == "PUT")
            #expect(r.url?.path == "/api/v2/crm/meetings/\(meetingID)/notes")
            #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer opsk_test_token")
            #expect(r.value(forHTTPHeaderField: "X-Namespace-Id") == workspaceID)
            let sent = object(body)
            #expect(sent["source"] as? String == "snazzy")
            #expect(sent["summary"] as? String == "Wants 2 servers in March.")
            #expect(sent["next_step"] as? String == "Send the quote by Friday")
            #expect(sent["transcript"] as? String == "Hello there.")
            #expect(sent["duration_seconds"] as? Int == 1260)
            #expect(sent["held"] == nil)
            var done = meetingJSON()
            done["status"] = "completed"
            done["notes"] = [["uuid": noteID, "source": "snazzy", "source_label": "Snazzy Pro", "summary": "Wants 2 servers in March.",
                              "next_step": "Send the quote by Friday", "has_transcript": true, "duration_seconds": 1260]]
            return (200, json(["success": true, "data": done]))
        }
        let notes = MeetingNotes(summary: "  Wants 2 servers in March. ", nextStep: "Send the quote\nby Friday",
                                 transcript: "Hello there.", durationSeconds: MeetingNotes.seconds(1259.6))
        let m = try await CRMClient(connection: connection("notes.test"), session: session).sendNotes(notes, meeting: meetingID.uppercased())
        #expect(m.status == "completed")
        #expect(m.notes.first?.hasTranscript == true)
        #expect(m.notes.first?.durationSeconds == 1260)
    }

    @Test func readsANoteWithItsTranscript() async throws {
        let session = CRMStub.session(host: "note.test") { r, _ in
            #expect(r.httpMethod == "GET")
            #expect(r.url?.path == "/api/v2/crm/meetings/\(meetingID)/notes/\(noteID)")
            return (200, json(["success": true, "data": ["uuid": noteID, "source": "snazzy", "summary": "S", "transcript": "T"]]))
        }
        let n = try await CRMClient(connection: connection("note.test"), session: session).note(meeting: meetingID, note: noteID)
        #expect(n.transcript == "T")
        #expect(n.hasTranscript)
    }

    @Test func onlyIdsGoIntoTheAddress() throws {
        let client = CRMClient(connection: connection("x.test"))
        #expect(throws: CRMError.self) { try client.notesRequest(MeetingNotes(summary: "x"), meeting: "../../api-keys") }
        #expect(throws: CRMError.self) { try client.noteRequest(meeting: meetingID, note: "a/b") }
        #expect(throws: CRMError(.invalid, "Write a summary first.")) { try client.notesRequest(MeetingNotes(summary: "  "), meeting: meetingID) }
    }

    @Test func errorsArePlainWordsWithoutStatusCodes() {
        let cases: [(Int, Data, CRMClient.Context, CRMError.Kind)] = [
            (401, json(["success": false, "error": "Invalid API key", "code": "AUTH"]), .notes, .signedOut),
            (403, json(["error": "Forbidden"]), .notes, .notAllowed),
            (404, Data("<html>Not Found</html>".utf8), .notes, .notFound),
            (409, json(["success": false, "error": "A cancelled meeting takes no notes", "code": "MEETING_CANCELLED"]), .notes, .cancelled),
            (413, Data(), .notes, .invalid),
            (422, json(["success": false, "error": "The summary is too long", "code": "MEETING_NOTES"]), .notes, .invalid),
            (500, json(["success": false, "error": "attempt to index a nil value", "code": "INTERNAL"]), .meetings, .server),
            (502, Data(), .meetings, .server),
            (404, Data(), .redeem(server: URL(string: "https://x.test")!), .codeWrong),
        ]
        for (status, body, context, kind) in cases {
            let e = CRMClient.failure(status: status, body: body, context: context)
            #expect(e.kind == kind, "status \(status)")
            #expect(!e.message.contains(String(status)), "status \(status): \(e.message)")
            #expect(!e.message.isEmpty)
        }
        // The server's deliberate words are shown; its own failures never are.
        #expect(CRMClient.failure(status: 409, body: cases[3].1, context: .notes).message == "A cancelled meeting takes no notes")
        #expect(!CRMClient.failure(status: 500, body: cases[6].1, context: .meetings).message.contains("nil value"))
        #expect(!CRMClient.failure(status: 401, body: cases[0].1, context: .notes).message.contains("Invalid API key"))
        #expect(CRMClient.failure(status: 403, body: cases[1].1, context: .notes).message.contains("Ask a workspace admin"))
    }

    @Test func aServerItCantReachSaysWhere() async throws {
        let session = CRMStub.session(host: "unused.test") { _, _ in (200, Data()) }
        let client = CRMClient(connection: connection("nowhere.test"), session: session)
        do {
            _ = try await client.meetings()
            Issue.record("expected an error")
        } catch let e as CRMError {
            #expect(e.kind == .unreachable)
            #expect(e.message.contains("nowhere.test"))
        }
    }
}

@Suite struct CRMConnectionStoreTests {
    @Test func keepsTheConnectionInTheSecretStore() throws {
        let secrets = InMemorySecretStore()
        let store = CRMConnectionStore(secrets: secrets)
        #expect(try store.load() == nil)
        let c = connection("store.test")
        try store.save(c)
        #expect(try store.load() == c)
        let raw = try #require(try secrets.secret(for: "wslcrm.connection"))
        #expect(raw.contains("opsk_test_token"))
        #expect(raw.contains(workspaceID))
        try store.delete()
        #expect(try store.load() == nil)
        #expect(try secrets.secret(for: "wslcrm.connection") == nil)
    }

    @Test func disconnectStopsTheKeyInWSLCRMThenForgetsIt() async throws {
        let secrets = InMemorySecretStore()
        let store = CRMConnectionStore(secrets: secrets)
        try store.save(connection("bye.test"))
        let session = CRMStub.session(host: "bye.test") { r, _ in
            #expect(r.httpMethod == "DELETE")
            #expect(r.url?.path == "/api/v2/me/app-link")
            #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer opsk_test_token")
            #expect(r.value(forHTTPHeaderField: "X-Namespace-Id") == workspaceID)
            return (200, json(["success": true, "data": ["disconnected": true]]))
        }
        #expect(try await store.disconnect(session: session) == .stopped)
        #expect(try store.load() == nil)
    }

    @Test func disconnectForgetsTheKeyEvenWhenWSLCRMCantBeTold() async throws {
        // The key was already removed in WSL CRM (or ran out).
        let gone = CRMConnectionStore(secrets: InMemorySecretStore())
        try gone.save(connection("gone.test"))
        let refused = CRMStub.session(host: "gone.test") { _, _ in (401, json(["success": false, "error": "Invalid API key"])) }
        #expect(try await gone.disconnect(session: refused) == .alreadyStopped)
        #expect(try gone.load() == nil)

        // No internet, or WSL CRM failing: forgotten here, with words on what to do.
        for (host, session) in [("offline.test", CRMStub.session(host: "unrelated.test") { _, _ in (200, Data()) }),
                                ("broken.test", CRMStub.session(host: "broken.test") { _, _ in (500, Data()) })] {
            let store = CRMConnectionStore(secrets: InMemorySecretStore())
            try store.save(connection(host))
            guard case .forgottenHereOnly(let words) = try await store.disconnect(session: session) else {
                Issue.record("expected forgottenHereOnly for \(host)")
                continue
            }
            #expect(words.contains("Settings → Connected apps"))
            #expect(!words.contains("500"))
            #expect(try store.load() == nil)
        }

        // Nothing saved: nothing to tell WSL CRM.
        #expect(try await CRMConnectionStore(secrets: InMemorySecretStore()).disconnect() == .alreadyStopped)
    }

    @Test func anUnreadableItemIsNoConnection() throws {
        let store = CRMConnectionStore(secrets: InMemorySecretStore(["wslcrm.connection": "{not json"]))
        #expect(try store.load() == nil)
    }

    @Test func olderItemsWithoutNewFieldsStillLoad() throws {
        let old = #"{"server":"https://crm.example.com","token":"opsk_x","workspace":{"uuid":"\#(workspaceID)"}}"#
        let c = try #require(try CRMConnectionStore(secrets: InMemorySecretStore(["wslcrm.connection": old])).load())
        #expect(c.token == "opsk_x")
        #expect(c.workspace.name == "")
        #expect(c.personLabel == "you")
    }
}

@Suite struct MeetingNotesTests {
    @Test func theSummaryIsCappedAtFourThousand() {
        let words = Array(repeating: "budget", count: 1_000).joined(separator: " ")  // 6,999 characters
        let capped = MeetingNotes.cap(words, characters: MeetingNotes.summaryLimit)
        #expect(MeetingNotes.length(capped) <= 4_000)
        #expect(MeetingNotes.length(capped) > 3_900)
        #expect(capped.hasSuffix("budget…"))  // cut at a word
        #expect(MeetingNotes.cap("Short.", characters: 4_000) == "Short.")
    }

    @Test func theCapCountsCharactersAsTheServerDoes() {
        // "£" is one character (two bytes): 3,000 of them fit.
        let pounds = String(repeating: "£", count: 3_000)
        #expect(MeetingNotes.cap(pounds, characters: 4_000) == pounds)
        let more = MeetingNotes.cap(String(repeating: "£", count: 5_000), characters: 4_000)
        #expect(MeetingNotes.length(more) == 4_000)
        #expect(more.hasSuffix("…"))
        // An emoji with a skin tone is two to the server; the cut never splits one.
        #expect(MeetingNotes.length("👍🏽") == 2)
        let emoji = MeetingNotes.cap(String(repeating: "👍🏽", count: 600), characters: 500)
        #expect(MeetingNotes.length(emoji) <= 500)
        #expect(emoji.dropLast().allSatisfy { $0 == "👍🏽" })
    }

    @Test func theBodyStaysWithinEveryLimit() {
        let notes = MeetingNotes(summary: String(repeating: "a", count: 5_000), nextStep: String(repeating: "b ", count: 400),
                                 transcript: String(repeating: "c", count: 250_000), durationSeconds: 100_000)
        let body = notes.body()
        #expect(MeetingNotes.length(body["summary"] as? String ?? "") == 4_000)
        #expect(MeetingNotes.length(body["next_step"] as? String ?? "") <= 500)
        #expect(MeetingNotes.length(body["transcript"] as? String ?? "") == 200_000)
        #expect(body["duration_seconds"] as? Int == 86_400)
        #expect(body["source"] as? String == "snazzy")
        #expect(MeetingNotes(summary: "S").body().keys.sorted() == ["source", "summary"])
    }

    @Test func aTranscriptAloneIsEnough() {
        #expect(MeetingNotes(transcript: "We talked.").problem == nil)
        #expect(MeetingNotes(summary: " \n").problem != nil)
        #expect(MeetingNotes.seconds(0) == nil)
        #expect(MeetingNotes.seconds(.nan) == nil)
        #expect(MeetingNotes.seconds(61.4) == 61)
    }

    @Test func readsTheModelsReply() {
        let n = MeetingNotes.parse("""
            Summary:
            Sam wants 2 GPU servers in March. Budget is £40k.
            Worried about delivery times.

            Next step: Send the quote by Friday
            """)
        #expect(n.summary == "Sam wants 2 GPU servers in March. Budget is £40k.\nWorried about delivery times.")
        #expect(n.nextStep == "Send the quote by Friday")
    }

    @Test func readsMarkdownAndNone() {
        let n = MeetingNotes.parse("""
            Here are the notes:
            **Summary:** They are happy with the trial.
            **Next step:** none.
            """)
        #expect(n.summary == "Here are the notes:\nThey are happy with the trial.")
        #expect(n.nextStep == "")
        let below = MeetingNotes.parse("## Summary\nAll good.\n## Next step\n- Book a demo")
        #expect(below.summary == "All good.")
        #expect(below.nextStep == "Book a demo")
    }

    @Test func readsJSONToo() {
        let n = MeetingNotes.parse("```json\n{\"summary\": \"Two servers.\", \"next_step\": \"Call back\"}\n```")
        #expect(n == MeetingNotes(summary: "Two servers.", nextStep: "Call back"))
        let plain = MeetingNotes.parse("Just a summary with no label.")
        #expect(plain.summary == "Just a summary with no label.")
        #expect(plain.nextStep == "")
    }

    @Test func theDraftIsCappedEvenWhenTheModelRambles() {
        let n = MeetingNotes.parse("Summary: " + String(repeating: "word ", count: 2_000) + "\nNext step: " + String(repeating: "x", count: 900))
        #expect(MeetingNotes.length(n.summary) <= 4_000)
        #expect(MeetingNotes.length(n.nextStep) <= 500)
    }

    @Test func thePromptFitsTheModel() {
        let p = MeetingNotes.prompt(transcript: String(repeating: "t", count: 10_000), meeting: "Intro call · Sam Lee", limit: 7_000)
        #expect(p.contains("Meeting: Intro call · Sam Lee"))
        #expect(p.contains(String(repeating: "t", count: 7_000) + " …"))
        #expect(!p.contains(String(repeating: "t", count: 7_001)))
        #expect(p.contains("Next step:"))
    }

    @Test func readsTheServersTimes() {
        let t = Date(timeIntervalSince1970: 1_798_106_400)  // 2026-12-24 10:00 UTC
        #expect(CRMDate.parse("2026-12-24 10:00:00+00") == t)
        #expect(CRMDate.parse("2026-12-24 10:00:00.123456+00") == t)
        #expect(CRMDate.parse("2026-12-24T10:00:00Z") == t)
        #expect(CRMDate.parse("2026-12-24T15:30:00+05:30") == t)
        #expect(CRMDate.parse("2026-12-24 10:00:00") == t)
        #expect(CRMDate.parse("soon") == nil)
        #expect(CRMDate.parse(nil) == nil)
    }
}
