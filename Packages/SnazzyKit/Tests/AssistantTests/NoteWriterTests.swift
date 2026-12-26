import Foundation
import SnazzyCore
import Testing
@testable import Assistant

@Suite struct NoteWriterTests {
    /// Answers with `reply` and remembers the requests.
    final class Fake: ModelProvider, @unchecked Sendable {
        let kind = ProviderKind.anthropic
        private let lock = NSLock()
        private var _requests: [ModelRequest] = []
        let stop: StopReason
        let reply: @Sendable (ModelRequest) -> String

        init(stop: StopReason = .endTurn, reply: @escaping @Sendable (ModelRequest) -> String = { _ in "ok" }) {
            self.stop = stop
            self.reply = reply
        }

        var requests: [ModelRequest] { lock.withLock { _requests } }
        func listModels() async throws -> [ModelInfo] { [] }
        func stream(_ request: ModelRequest) -> AsyncThrowingStream<StreamEvent, Error> {
            lock.withLock { _requests.append(request) }
            return AsyncThrowingStream {
                $0.yield(.completed(message: ChatMessage(role: .assistant, parts: [.text(reply(request))]),
                                    stopReason: stop, usage: TokenUsage(), servedBy: nil))
                $0.finish()
            }
        }
    }

    static func note(_ texts: [String], marks: [VoiceNote.Mark] = []) -> VoiceNote {
        let segments = texts.enumerated().map { VoiceNote.Segment(start: Double($0) * 10, end: Double($0) * 10 + 5, text: $1) }
        return VoiceNote(transcript: VoiceNote.transcript(from: segments), segments: segments, marks: marks, device: "iPhone")
    }

    @Test func shortNoteIsOneRequest() async throws {
        let fake = Fake()
        let note = Self.note(["The login page times out.", "Sam will fix it by Friday."], marks: [.init(at: 12)])
        #expect(try await NoteWriter(provider: fake, model: "m").write(.summary, from: note, redact: false) == "ok")
        #expect(fake.requests.count == 1)
        let text = fake.requests[0].messages[0].text
        #expect(text.contains("[0:10] Sam will fix it by Friday."))
        #expect(text.contains("[Marked as important at 0:12] Sam will fix it"))
    }

    @Test func longNoteIsReadInPartsWithNothingLost() async throws {
        let fake = Fake { $0.system == NoteWriter.extract ? "- note" : "final" }
        let words = (0..<200).map { "word\($0) is said here." }
        let out = try await NoteWriter(provider: fake, model: "m", budget: 1_000).write(.summary, from: Self.note(words), redact: false)
        #expect(out == "final")
        let read = fake.requests.dropLast().map { $0.messages[0].text }.joined()
        for w in words { #expect(read.contains(w)) }
        #expect(fake.requests.last!.messages[0].text.contains("<meeting_notes>"))
    }

    @Test func tooLongFailsInsteadOfLooping() async {
        let fake = Fake { $0.messages[0].text }
        await #expect(throws: VoiceNoteError.self) {
            try await NoteWriter(provider: fake, model: "m", budget: 500)
                .write(.summary, from: Self.note(Array(repeating: "talk talk talk talk talk", count: 100)), redact: false)
        }
    }

    @Test func promptUsesTheReviewedSummary() async throws {
        let fake = Fake()
        let writer = NoteWriter(provider: fake, model: "m", budget: 1_000)
        _ = try await writer.write(.prompt, from: Self.note(["Fix the cash."]), summary: "Fix the cache.", redact: false)
        #expect(fake.requests[0].messages[0].text.contains("<summary>\nFix the cache."))
        // Too big together: the summary alone.
        _ = try await writer.write(.prompt, from: Self.note(["Fix the cash."]), summary: String(repeating: "s", count: 990), redact: false)
        #expect(!fake.requests[1].messages[0].text.contains("<transcript>"))
        #expect(fake.requests.count == 2)
    }

    @Test func secretsAreHiddenWhenTheTextLeaves() async throws {
        let fake = Fake()
        let key = "ghp_" + String(repeating: "a", count: 36)
        _ = try await NoteWriter(provider: fake, model: "m").write(.prompt, from: Self.note(["Use \(key) now"]), summary: key, redact: true)
        #expect(!fake.requests[0].messages[0].text.contains(key))
    }

    @Test func unfinishedAnswersAreErrors() async {
        for stop in [StopReason.maxTokens, .refusal] {
            await #expect(throws: VoiceNoteError.self) {
                try await NoteWriter(provider: Fake(stop: stop), model: "m").write(.summary, from: Self.note(["Hello."]), redact: false)
            }
        }
        await #expect(throws: VoiceNoteError.self) {
            try await NoteWriter(provider: Fake(), model: "m").write(.summary, from: Self.note([]), redact: false)
        }
    }

    @Test func splitKeepsEverythingWithinTheLimit() {
        let text = "one two three\n" + String(repeating: "é", count: 40) + "\nlast line of words here"
        let parts = NoteWriter.split(text, limit: 20)
        #expect(parts.allSatisfy { $0.utf8.count <= 20 })
        let bare: (String) -> String = { $0.filter { !$0.isWhitespace } }
        #expect(bare(parts.joined()) == bare(text))
    }

    /// A made-up meeting through the real on-device model:
    /// SNAZZY_NOTES_LIVE=1 swift test --filter NoteWriterTests
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAZZY_NOTES_LIVE"] == "1"), arguments: [0, 120])
    func live(fillerLines: Int) async throws {
        let small = ["Right, so checkout. Customers get a five oh two when the basket has more than fifty items.",
                     "I think it's the pricing service timing out, but nobody has checked the logs.",
                     "OK, Priya, can you fix that by Thursday? Yes, I'll take it.",
                     "Also the order emails go out twice since the last release. We agreed we fix that this week too.",
                     "Should we move to Kafka at some point? Maybe, not now.",
                     "We can't change the public API, the mobile app depends on it.",
                     "And Tom will book the room for the retro."]
        let filler = (0..<fillerLines).map { "We talked for a while about the holiday rota and lunch, item number \($0)." }
        let writer = NoteWriter(provider: try AppleOnDeviceProvider(), model: ProviderKind.appleModelID)
        let note = Self.note(small + filler)
        let summary = try await writer.write(.summary, from: note, redact: false)
        let prompt = try await writer.write(.prompt, from: note, summary: summary, redact: false)
        print("=== \(fillerLines) filler lines: SUMMARY\n\(summary)\n=== PROMPT\n\(prompt)")
    }
}
