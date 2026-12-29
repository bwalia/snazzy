import AppKit
import Assistant
import CRMLink
import Foundation
import Observation
import SnazzyCore

/// Where notes for WSL CRM come from: a voice note or a recording's text.
struct CRMNotesSource: Identifiable, Equatable {
    var id: String
    var title: String
    var transcript: String
    /// Seconds of audio (0 when unknown).
    var duration: Double
}

/// Snazzy Pro ↔ WSL CRM: connect with a one-time code, list the person's
/// meetings, and send notes (a summary and next step the person checked, with
/// the transcript). Settings › WSL CRM, the Send sheet and the assistant's
/// tools all call these methods. The connection (server, workspace and app
/// key) lives in the Keychain only.
@MainActor @Observable
final class CRMController {
    private(set) var connection: CRMConnection?
    /// A connect link opened from a browser or an email, waiting in Settings ›
    /// WSL CRM for the person to confirm. Never connects by itself, so a link
    /// from someone else can't send notes to their server.
    var pendingLink: CRMConnectLink?
    /// A problem with a link that was opened, shown in Settings › WSL CRM.
    var linkProblem: String?
    /// Opens Settings on the WSL CRM tab.
    var settingsRequest = 0

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private let store: CRMConnectionStore
    @ObservationIgnored var session: URLSession = .shared

    init(app: AppModel, secrets: any SecretStore) {
        self.app = app
        store = CRMConnectionStore(secrets: secrets)
        do {
            connection = try store.load()
        } catch {
            Log.keychain.error("WSL CRM connection not read: \(error.localizedDescription, privacy: .public)")
        }
    }

    var isConnected: Bool { connection != nil }

    // MARK: Connecting

    /// A `snazzypro://connect?server=…&code=…` link: shown in Settings for the person to confirm.
    func open(_ url: URL) {
        if let link = CRMConnectLink(link: url.absoluteString) {
            pendingLink = link
            linkProblem = nil
        } else {
            pendingLink = nil
            linkProblem = "That link can't be used: it needs WSL CRM's https address and a code. Make a new code in WSL CRM: Settings → Connected apps."
        }
        settingsRequest += 1
    }

    /// Swaps the code for an app key and keeps it in the Keychain (replacing any earlier connection).
    @discardableResult
    func connect(_ link: CRMConnectLink) async throws -> CRMConnection {
        let c = try await CRMClient.redeem(link, deviceName: Host.current().localizedName ?? "Mac", session: session)
        try store.save(c)
        connection = c
        pendingLink = nil
        linkProblem = nil
        Log.app.info("Connected to WSL CRM at \(c.serverName, privacy: .public)")
        return c
    }

    /// Stops this Mac's key in WSL CRM, then forgets it here (even when WSL
    /// CRM can't be reached). The outcome says whether WSL CRM was told.
    @discardableResult
    func disconnect() async throws -> CRMConnectionStore.Disconnected {
        let outcome = try await store.disconnect(session: session)
        connection = nil
        if case .forgottenHereOnly = outcome { Log.app.info("WSL CRM key forgotten here; the server wasn't told") }
        return outcome
    }

    /// Forgets a key WSL CRM no longer accepts, so the person can connect again.
    func forget() throws {
        try store.delete()
        connection = nil
    }

    private func client() throws -> CRMClient {
        guard let connection else {
            throw CaptureActionError(message: "Snazzy Pro isn't connected to WSL CRM yet. Connect it in Settings › WSL CRM.")
        }
        return CRMClient(connection: connection, session: session)
    }

    // MARK: Meetings and notes

    func meetings(_ when: CRMClient.When = .recent, everyone: Bool = false) async throws -> [CRMMeeting] {
        try await client().meetings(when: when, everyone: everyone)
    }

    /// Notes on a meeting. Sending again replaces them, so a retry is safe.
    func send(_ notes: MeetingNotes, to meeting: String) async throws -> CRMMeeting {
        let m = try await client().sendNotes(notes, meeting: meeting)
        app.chat.logSession("wslcrm_notes_sent", ["meeting": .string(m.uuid), "transcript": .bool(notes.transcript != nil)])
        return m
    }

    /// Whether the Writing model runs on this Mac (then drafting needs no review).
    var draftStaysOnMac: Bool { app.settings.runsOnThisMac(app.settings.selection(for: .writing).provider) }

    /// A summary and one next step from the transcript, written by the Writing
    /// model. Only the transcript is sent, and only after review if the model
    /// is in the cloud. The person checks and edits the result before sending.
    func draft(transcript: String, meeting: String?) async throws -> MeetingNotes {
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CaptureActionError(message: "There's no text to summarise yet.")
        }
        let selection = app.settings.selection(for: .writing)
        if let reason = app.unavailableReason(selection.provider) { throw CaptureActionError(message: reason) }
        let provider = try app.makeProvider(selection.provider)
        // The on-device model has a small context: send less of a long transcript.
        let limit = selection.provider == .appleOnDevice ? 7_000 : 120_000
        let prompt = MeetingNotes.prompt(transcript: transcript, meeting: meeting, limit: limit)
        if !app.settings.runsOnThisMac(selection.provider) {
            guard CloudReview.confirm(provider: app.settings.recipientName(selection.provider), what: "this transcript", text: prompt,
                                      note: "Your Writing model (\(selection.model)) drafts the notes. Choose a local model in Settings › Models to keep it on this Mac.")
            else { throw CaptureActionError(message: "Not sent to the model. Write the summary yourself, or choose a local Writing model.") }
        }
        var reply = ""
        let request = ModelRequest(model: selection.model, system: "You write short, accurate meeting notes for a sales team.",
                                   messages: [.user(prompt)], maxTokens: 1_500, effort: selection.provider == .anthropic ? "low" : nil)
        for try await event in provider.stream(request) {
            if case .completed(let message, _, _, _) = event { reply = message.text }
        }
        let notes = MeetingNotes.parse(reply)
        guard !notes.summary.isEmpty else {
            throw CaptureActionError(message: "The model didn't write a summary. Try again, or write it yourself.")
        }
        return notes
    }

    // MARK: Assistant

    func stateJSON() -> JSONValue {
        guard let c = connection else { return ["connected": false, "how": "Settings › WSL CRM: paste the link or type the code made in WSL CRM (Settings → Connected apps)."] }
        return ["connected": true, "workspace": .string(c.workspace.name), "server": .string(c.serverName)]
    }

    func meetingsJSON(_ meetings: [CRMMeeting]) -> JSONValue {
        ["meetings": .array(meetings.map { m in
            var o: [String: JSONValue] = ["id": .string(m.uuid), "title": .string(m.label), "status": .string(m.status),
                                          "notes_from_snazzy": .bool(m.notes.contains { $0.source == "snazzy" })]
            if let d = m.startDate { o["starts"] = .string(d.formatted(.iso8601)) }
            return .object(o)
        })]
    }
}
