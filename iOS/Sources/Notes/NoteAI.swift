import Assistant
import Observation
import SnazzyCore
import SwiftUI

/// Writes a meeting summary or a technical prompt from a note, with the AI chosen
/// in AI Settings. Runs only when asked, one at a time, and carries on if the note is closed.
@MainActor @Observable
final class NoteAI {
    struct Job: Equatable {
        var note: String
        var document: VoiceNoteDocument
        var progress = "Starting…"
    }

    private(set) var job: Job?
    /// Why the last one failed, by note.
    private(set) var problems: [String: String] = [:]
    /// Goes up when a document is saved, so views read it again.
    private(set) var saved = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    func write(_ document: VoiceNoteDocument, from note: VoiceNote, store: VoiceNoteStore, studio: StudioModel) {
        guard job == nil else { return }
        problems[note.id] = nil
        let writer: NoteWriter
        do {
            writer = NoteWriter(provider: try studio.makeProvider(), model: studio.model)
        } catch {
            problems[note.id] = error.localizedDescription
            return
        }
        let redact = studio.recipient != nil
        job = Job(note: note.id, document: document)
        task = Task {
            do {
                let text = try await writer.write(document, from: note, summary: store.document(.summary, for: note.id), redact: redact) { step in
                    await MainActor.run { self.job?.progress = step }
                }
                try Task.checkCancellation()
                try store.save(text, as: document, for: note.id)
                saved += 1
            } catch {
                if !Task.isCancelled { problems[note.id] = error.localizedDescription }
            }
            job = nil
        }
    }

    func cancel() { task?.cancel() }
}

/// In a note: write, open and rewrite its summary and technical prompt.
struct NoteDocumentsSection: View {
    @Environment(NoteAI.self) private var ai
    @Environment(StudioModel.self) private var studio
    @Environment(VoiceNotesModel.self) private var notes
    let note: VoiceNote
    @State private var asking: VoiceNoteDocument?
    @State private var showSettings = false

    var body: some View {
        let _ = ai.saved
        Section {
            ForEach(VoiceNoteDocument.allCases) { document in
                if let job = ai.job, job.note == note.id, job.document == document {
                    HStack {
                        ProgressView()
                        Text(job.progress).foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { ai.cancel() }.buttonStyle(.borderless)
                    }
                } else if notes.store.document(document, for: note.id) != nil {
                    NavigationLink {
                        NoteDocumentView(note: note, document: document)
                    } label: { Label(document.title, systemImage: document.icon) }
                        .swipeActions {
                            Button("Rewrite") { start(document) }.tint(.indigo).disabled(!canWrite)
                        }
                        .contextMenu {
                            Button { start(document) } label: { Label("Rewrite", systemImage: "arrow.clockwise") }.disabled(!canWrite)
                        }
                } else {
                    Button { start(document) } label: { Label("Write \(document.title)", systemImage: document.icon) }
                        .disabled(!canWrite)
                }
            }
            if let problem = ai.problems[note.id] {
                Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        } header: {
            HStack {
                Text("AI")
                Spacer()
                Button("AI Settings") { showSettings = true }.font(.caption)
            }
        } footer: {
            Text(footer)
        }
        .sheet(isPresented: $showSettings) { StudioSettings().environment(studio) }
        .alert(asking.map { "\(exists($0) ? "Rewrite" : "Write") \($0.title)?" } ?? "",
               isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { document in
            Button(studio.recipient == nil ? "Rewrite" : "Send") { write(document) }
            Button("Cancel", role: .cancel) {}
        } message: { document in
            Text(question(document))
        }
    }

    private var canWrite: Bool {
        ai.job == nil && studio.unavailableReason == nil && !note.transcript.isEmpty && !notes.polishing.contains(note.id)
    }

    private var footer: String {
        if let reason = studio.unavailableReason { return reason }
        if notes.polishing.contains(note.id) { return "Transcribing the whole recording. You can write a summary when it's done." }
        if let recipient = studio.recipient { return "Written by \(recipient) (\(studio.model)). You're asked before anything is sent." }
        return "Written on this device. For a long or very technical meeting, a larger model in AI Settings gives better results."
    }

    private func exists(_ document: VoiceNoteDocument) -> Bool { notes.store.document(document, for: note.id) != nil }

    private func question(_ document: VoiceNoteDocument) -> String {
        var parts: [String] = []
        if let recipient = studio.recipient {
            let words = note.transcript.split(whereSeparator: \.isWhitespace).count
            let summary = document == .prompt && exists(.summary) ? " and its summary" : ""
            parts.append("The transcript (\(words) words)\(summary) will be sent to \(recipient). The audio stays on this device.")
        }
        if exists(document) { parts.append("This replaces the current one, including your edits.") }
        return parts.joined(separator: " ")
    }

    private func start(_ document: VoiceNoteDocument) {
        if studio.recipient != nil || exists(document) { asking = document } else { write(document) }
    }

    private func write(_ document: VoiceNoteDocument) {
        ai.write(document, from: notes.note(note.id) ?? note, store: notes.store, studio: studio)
    }
}

private extension VoiceNoteDocument {
    var icon: String {
        switch self {
        case .summary: "list.bullet.clipboard"
        case .prompt: "terminal"
        }
    }
}

/// The summary or prompt: check it, correct it, copy or share it.
private struct NoteDocumentView: View {
    @Environment(VoiceNotesModel.self) private var notes
    let note: VoiceNote
    let document: VoiceNoteDocument
    @State private var text = ""
    @State private var saved = ""
    @State private var problem: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(document == .summary
                 ? "AI can mishear names and terms. Correct them here: the technical prompt uses this summary."
                 : "Check this before you give it to a coding agent such as Claude Code.")
                .font(.caption).foregroundStyle(.secondary)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            TextEditor(text: $text)
        }
        .padding(.horizontal)
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                ShareLink(item: text)
            }
        }
        .onAppear {
            saved = notes.store.document(document, for: note.id) ?? ""
            text = saved
        }
        .onChange(of: text) { _, _ in copied = false }
        .task(id: text) {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { save() }
        }
        .onDisappear { save() }
    }

    private func save() {
        guard text != saved else { return }
        do {
            try notes.store.save(text, as: document, for: note.id)
            saved = text
            problem = nil
        } catch {
            problem = "Your changes couldn't be saved: \(error.localizedDescription)"
        }
    }
}
