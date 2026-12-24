import Foundation

/// Notes on a WSL CRM meeting: a summary and one next step (drafted by Snazzy's
/// assistant, checked and edited by the person), with the transcript and the
/// call's length. Always sent as source "snazzy".
public struct MeetingNotes: Equatable, Sendable {
    /// The server's limits, in characters. It counts Unicode scalars ("£" is
    /// one, an emoji with a skin tone two), as `length` does.
    public static let summaryLimit = 4_000
    public static let nextStepLimit = 500
    public static let transcriptLimit = 200_000

    public var summary: String
    public var nextStep: String
    public var transcript: String?
    /// How long the call was, in seconds.
    public var durationSeconds: Int?

    /// A text's length as the server counts it (Unicode scalars).
    public static func length(_ text: String) -> Int { text.unicodeScalars.count }

    public init(summary: String = "", nextStep: String = "", transcript: String? = nil, durationSeconds: Int? = nil) {
        self.summary = summary
        self.nextStep = nextStep
        self.transcript = transcript
        self.durationSeconds = durationSeconds
    }

    /// The call's length as the server takes it: whole seconds, up to a day.
    public static func seconds(_ duration: Double) -> Int? {
        guard duration.isFinite, duration > 0 else { return nil }
        return min(Int(duration.rounded()), 86_400)
    }

    /// Why these notes can't be sent yet, in plain words; nil when they can.
    public var problem: String? {
        let hasSummary = !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTranscript = !(transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasSummary || hasTranscript ? nil : "Write a summary first."
    }

    /// The request body, with every text within the server's limits.
    public func body() -> [String: Any] {
        var out: [String: Any] = ["source": "snazzy"]
        let s = Self.cap(summary.trimmingCharacters(in: .whitespacesAndNewlines), characters: Self.summaryLimit)
        if !s.isEmpty { out["summary"] = s }
        let n = Self.cap(Self.oneLine(nextStep), characters: Self.nextStepLimit)
        if !n.isEmpty { out["next_step"] = n }
        if let t = transcript?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            out["transcript"] = Self.cap(t, characters: Self.transcriptLimit)
        }
        if let d = durationSeconds { out["duration_seconds"] = max(0, min(d, 86_400)) }
        return out
    }

    /// The text cut to at most `limit` characters (as the server counts them),
    /// at a word where one is near, ending in "…". Never splits an emoji.
    /// Unchanged when it already fits.
    public static func cap(_ text: String, characters limit: Int) -> String {
        guard length(text) > limit else { return text }
        let ellipsis = "…"
        let room = limit - length(ellipsis)
        guard room > 0 else { return "" }
        var used = 0
        var end = text.startIndex
        for i in text.indices {
            let size = text[i].unicodeScalars.count
            if used + size > room { break }
            used += size
            end = text.index(after: i)
        }
        var cut = text[..<end]
        // Back to the last space, unless that loses more than a fifth.
        if let space = cut.lastIndex(where: \.isWhitespace),
           cut.distance(from: cut.startIndex, to: space) > cut.count * 4 / 5 {
            cut = cut[..<space]
        }
        return cut.trimmingCharacters(in: .whitespacesAndNewlines) + ellipsis
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: Drafting with Snazzy's assistant

    /// What the Writing model is asked. `limit`: how much of the transcript it
    /// can read (Apple's on-device model has a small context).
    public static func prompt(transcript: String, meeting: String?, limit: Int) -> String {
        var text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > limit { text = String(text.prefix(limit)) + " …" }
        let about = meeting.map { "Meeting: \($0)\n" } ?? ""
        return """
            Write notes on this meeting with a customer for the team's CRM. Reply in exactly this form:
            Summary:
            <at most 150 words: what they want, numbers, dates, worries, and what was agreed>
            Next step: <one short action for us, or "none">

            Use only what is in the transcript. Don't invent names, prices or dates.

            \(about)Transcript:
            \(text)
            """
    }

    /// The model's reply read into a summary and a next step (any extra words
    /// around them dropped). Caps both to the server's limits.
    public static func parse(_ reply: String) -> MeetingNotes {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
                .filter { !$0.hasPrefix("```") }.joined(separator: "\n")
        }
        if let json = parseJSON(text) { return json }
        var summary: [String] = []
        var next = ""
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)[...]
        while let line = lines.popFirst() {
            if let rest = labelled(line, "next step") ?? labelled(line, "next steps") {
                next = rest.isEmpty ? (lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "") : rest
                break
            }
            if let rest = labelled(line, "summary") {
                if !rest.isEmpty { summary.append(rest) }
                continue
            }
            summary.append(line)
        }
        next = clean(next)
        if ["none", "n/a", "na", "-", "nothing", "no next step"].contains(next.lowercased().trimmingCharacters(in: .punctuationCharacters)) {
            next = ""
        }
        let s = summary.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return MeetingNotes(summary: cap(s, characters: summaryLimit), nextStep: cap(oneLine(next), characters: nextStepLimit))
    }

    /// The rest of a line that starts with the label ("**Next step:** Send the quote" → "Send the quote").
    static func labelled(_ line: String, _ label: String) -> String? {
        let t = clean(line)
        guard t.lowercased().hasPrefix(label) else { return nil }
        let rest = t.dropFirst(label.count)
        guard let first = rest.first else { return "" }
        guard first == ":" || first == "-" || first == "–" || first == "—" else { return nil }
        return clean(String(rest.dropFirst()))
    }

    /// Without Markdown decoration (#, **, _, leading bullets) at either end.
    static func clean(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("- ") || t.hasPrefix("• ") { t.removeFirst(2) }
        while let f = t.first, "#*_>".contains(f) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) }
        while let l = t.last, "*_".contains(l) { t.removeLast() }
        t = t.replacingOccurrences(of: "**", with: "")
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func parseJSON(_ text: String) -> MeetingNotes? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
              let summary = object["summary"] as? String else { return nil }
        let next = (object["next_step"] as? String) ?? (object["nextStep"] as? String) ?? ""
        return MeetingNotes(summary: cap(summary.trimmingCharacters(in: .whitespacesAndNewlines), characters: summaryLimit),
                            nextStep: cap(oneLine(next), characters: nextStepLimit))
    }
}
