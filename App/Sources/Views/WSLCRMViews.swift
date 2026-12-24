import CRMLink
import SnazzyCore
import SwiftUI

/// Settings › WSL CRM: connect with a code made in WSL CRM, see who and which
/// workspace is connected, disconnect.
struct WSLCRMSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmDisconnect = false
    @State private var disconnecting = false
    @State private var problem: String?

    var body: some View {
        let crm = model.crm!
        Form {
            if let c = crm.connection {
                Section {
                    LabeledContent("Workspace", value: c.workspace.name.isEmpty ? "—" : c.workspace.name)
                    LabeledContent("Signed in as", value: c.personLabel)
                    LabeledContent("Server", value: c.serverName)
                    if let until = c.expiryDate {
                        LabeledContent("Works until", value: until.formatted(date: .long, time: .omitted))
                    }
                    HStack {
                        if disconnecting { ProgressView().controlSize(.small); Text("Disconnecting…").foregroundStyle(.secondary) }
                        Spacer()
                        Button("Disconnect…", role: .destructive) { confirmDisconnect = true }.disabled(disconnecting)
                    }
                } header: {
                    Text("Connected to WSL CRM")
                } footer: {
                    Text("Snazzy Pro can only list your meetings and add notes to them. Disconnect stops its key in WSL CRM and forgets it on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let problem {
                Section { Text(problem).font(.callout).foregroundStyle(.orange) }
            }
            if crm.connection == nil || crm.pendingLink != nil || crm.linkProblem != nil {
                CRMConnectSection()
            }
            Section {
                Text("Record a voice note during or after a meeting, then choose Send to WSL CRM. Snazzy's assistant drafts a summary and one next step from what was said; you check and change them before anything is sent. The notes appear on the lead in WSL CRM.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: {
                Text("How it works")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Disconnect from WSL CRM?", isPresented: $confirmDisconnect) {
            Button("Disconnect", role: .destructive) {
                problem = nil
                disconnecting = true
                Task { @MainActor in
                    defer { disconnecting = false }
                    do {
                        if case .forgottenHereOnly(let words) = try await crm.disconnect() { problem = words }
                    } catch {
                        problem = "Couldn't remove the key from the Keychain. Try again."
                    }
                }
            }
        } message: {
            Text("To connect again, make a new code in WSL CRM: Settings → Connected apps.")
        }
    }
}

/// Paste the link from WSL CRM, or type its code and the server's address.
/// A link opened from outside waits here for the person to confirm.
struct CRMConnectSection: View {
    @Environment(AppModel.self) private var model
    @State private var input = ""
    @State private var server = ""
    @State private var connecting = false
    @State private var problem: String?

    var body: some View {
        let crm = model.crm!
        Section {
            if let link = crm.pendingLink {
                Text("Connect Snazzy Pro to the WSL CRM at **\(link.server.host() ?? link.server.absoluteString)** with the code **\(link.displayCode)**?")
                Text("Only connect if you made this code yourself in WSL CRM just now.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Not Now") { crm.pendingLink = nil }
                    Button("Connect") { connect(link) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(connecting)
                }
            } else {
                if let why = crm.linkProblem { Text(why).font(.callout).foregroundStyle(.red) }
                TextField("Link or code", text: $input, prompt: Text("snazzypro://connect?… or K7QM-4XPA"))
                    .onSubmit(connectTyped)
                if CRMConnectLink(link: input) == nil {
                    TextField("Server", text: $server, prompt: Text("crm.example.com"))
                        .onSubmit(connectTyped)
                }
                HStack {
                    Text("Make a code in WSL CRM: Settings → Connected apps → Snazzy Pro. It works once, for 10 minutes.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Connect", action: connectTyped)
                        .keyboardShortcut(.defaultAction)
                        .disabled(connecting || input.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if connecting {
                HStack { ProgressView().controlSize(.small); Text("Connecting…").foregroundStyle(.secondary) }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
        } header: {
            Text(crm.connection == nil ? "Connect to WSL CRM" : "Connect to another workspace")
        }
        .onChange(of: input) { _, new in
            // A pasted link fills in its own server.
            if let link = CRMConnectLink(link: new) { server = link.server.absoluteString }
        }
    }

    private func connectTyped() {
        if let link = CRMConnectLink(link: input) { return connect(link) }
        guard CRMConnectLink.normalise(input) != nil else {
            problem = "That isn't a WSL CRM code. Paste the link from WSL CRM, or type the 8-letter code (like K7QM-4XPA)."
            return
        }
        guard let link = CRMConnectLink(server: server, code: input) else {
            problem = "Type WSL CRM's server address (like crm.example.com). It must be a secure (https) address."
            return
        }
        connect(link)
    }

    private func connect(_ link: CRMConnectLink) {
        problem = nil
        connecting = true
        Task { @MainActor in
            defer { connecting = false }
            do {
                try await model.crm.connect(link)
                input = ""
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// Send notes to a meeting in WSL CRM: pick the meeting, check the summary and
/// next step Snazzy's assistant drafted, then send.
struct CRMSendSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let source: CRMNotesSource
    /// When the notes were made, to suggest the meeting nearest to it.
    var madeAt: Date?

    @State private var meetings: [CRMMeeting] = []
    @State private var meetingID: String?
    @State private var everyone = false
    @State private var loading = false
    @State private var summary = ""
    @State private var nextStep = ""
    @State private var includeTranscript = true
    @State private var drafting = false
    @State private var sending = false
    @State private var problem: String?
    @State private var signedOut = false
    @State private var sent: CRMMeeting?

    var body: some View {
        let crm = model.crm!
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Send to WSL CRM").font(.title2.bold())
                Text(source.duration > 0 ? "\(source.title) · \(VoiceNote.clock(source.duration))" : source.title)
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            if crm.connection == nil {
                Form { CRMConnectSection() }.formStyle(.grouped).frame(minHeight: 260)
                HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
            } else if let sent {
                Label("Sent to “\(sent.label)”. The notes are on the lead in WSL CRM.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            } else {
                form(crm)
            }
        }
        .padding(20)
        .frame(width: 580)
        .task(id: crm.connection?.workspace.uuid) {
            guard crm.isConnected else { return }
            await load()
            if summary.isEmpty, crm.draftStaysOnMac, !source.transcript.isEmpty { await draft() }
        }
    }

    @ViewBuilder private func form(_ crm: CRMController) -> some View {
        HStack {
            Picker("Meeting", selection: $meetingID) {
                Text(loading ? "Loading meetings…" : "Choose a meeting").tag(String?.none)
                ForEach(meetings) { m in Text(row(m)).tag(String?.some(m.uuid)) }
            }
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh the meetings").disabled(loading)
        }
        HStack {
            Toggle("Include the team's meetings", isOn: $everyone)
                .onChange(of: everyone) { _, _ in Task { await load() } }
            Spacer()
            if !loading && meetings.isEmpty {
                Text("No meetings from the last 3 days to tomorrow. Book it in WSL CRM, then refresh.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Summary").font(.headline)
                Spacer()
                if drafting { ProgressView().controlSize(.small); Text("Writing…").font(.caption).foregroundStyle(.secondary) }
                Button(summary.isEmpty ? "Write with AI" : "Write Again") { Task { await draft() } }
                    .disabled(drafting || source.transcript.isEmpty)
                    .help(crm.draftStaysOnMac ? "Your Writing model drafts it on this Mac." : "Your Writing model is in the cloud: you'll see what's sent first.")
            }
            TextEditor(text: $summary)
                .font(.body).frame(minHeight: 140)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            Text("\(MeetingNotes.length(summary).formatted()) / \(MeetingNotes.summaryLimit.formatted())")
                .font(.caption).monospacedDigit()
                .foregroundStyle(MeetingNotes.length(summary) > MeetingNotes.summaryLimit ? .red : .secondary)
        }
        TextField("Next step", text: $nextStep, prompt: Text("One action for the team, like “Send the quote”"))
        Toggle(transcriptLabel, isOn: $includeTranscript).disabled(source.transcript.isEmpty)
        if let problem {
            HStack {
                Text(problem).font(.callout).foregroundStyle(.red)
                if signedOut { Button("Connect Again") { try? crm.forget() } }
            }
        }
        HStack {
            if let c = crm.connection {
                Text("Goes to \(c.workspace.name.isEmpty ? c.serverName : c.workspace.name). Sending again replaces these notes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(sending ? "Sending…" : "Send") { Task { await send() } }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSend)
        }
    }

    private var notes: MeetingNotes {
        MeetingNotes(summary: summary, nextStep: nextStep,
                     transcript: includeTranscript && !source.transcript.isEmpty ? source.transcript : nil,
                     durationSeconds: MeetingNotes.seconds(source.duration))
    }

    private var canSend: Bool {
        meetingID != nil && !sending && !drafting && notes.problem == nil
            && MeetingNotes.length(summary) <= MeetingNotes.summaryLimit && MeetingNotes.length(nextStep) <= MeetingNotes.nextStepLimit
    }

    private var transcriptLabel: String {
        let words = source.transcript.split(whereSeparator: \.isWhitespace).count
        let cut = MeetingNotes.length(source.transcript) > MeetingNotes.transcriptLimit ? ", the first 200,000 characters" : ""
        return "Include what was said (\(words.formatted()) words\(cut))"
    }

    private func row(_ m: CRMMeeting) -> String {
        guard let d = m.startDate else { return m.label }
        let day = Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInYesterday(d) ? "Yesterday"
            : Calendar.current.isDateInTomorrow(d) ? "Tomorrow" : d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(m.label) · \(day) \(d.formatted(date: .omitted, time: .shortened))"
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            meetings = try await model.crm.meetings(.recent, everyone: everyone)
            if let id = meetingID, !meetings.contains(where: { $0.uuid == id }) { meetingID = nil }
            if meetingID == nil, let madeAt {
                // The meeting nearest to when the notes were made, within two hours.
                meetingID = meetings.compactMap { m in m.startDate.map { (m.uuid, abs($0.timeIntervalSince(madeAt))) } }
                    .filter { $0.1 < 2 * 3600 }.min { $0.1 < $1.1 }?.0
            }
            if problem != nil && !signedOut { problem = nil }
        } catch {
            show(error)
        }
    }

    private func draft() async {
        drafting = true
        defer { drafting = false }
        do {
            let label = meetings.first { $0.uuid == meetingID }?.label
            let d = try await model.crm.draft(transcript: source.transcript, meeting: label)
            summary = d.summary
            if !d.nextStep.isEmpty { nextStep = d.nextStep }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func send() async {
        guard let meetingID else { return }
        sending = true
        defer { sending = false }
        do {
            sent = try await model.crm.send(notes, to: meetingID)
        } catch {
            show(error)
        }
    }

    private func show(_ error: Error) {
        signedOut = (error as? CRMError)?.kind == .signedOut
        problem = error.localizedDescription
    }
}

extension CRMNotesSource {
    init(_ note: VoiceNote) {
        self.init(id: note.id, title: note.displayTitle, transcript: note.transcript, duration: note.duration)
    }
}
