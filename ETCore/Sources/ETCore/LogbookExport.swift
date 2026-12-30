import Foundation

/// A transcript's turns as a file to keep or share (plans/009): Markdown to
/// read, JSON Lines for a program. Only the turns it is given (the branch
/// on the screen, as far as it is loaded), never the placeholder before the
/// first prompt; a partial export says so at its top.
public enum LogbookExport {
    public struct Header: Sendable {
        public var title: String
        public var agent: String
        public var machine: String
        public var folder: String?
        public var sessionId: String
        /// Earlier turns were not loaded.
        public var partial: Bool

        public init(title: String, agent: String, machine: String, folder: String?, sessionId: String, partial: Bool) {
            self.title = title
            self.agent = agent
            self.machine = machine
            self.folder = folder
            self.sessionId = sessionId
            self.partial = partial
        }
    }

    public static func markdown(_ header: Header, turns: [Transcript.Turn]) -> String {
        var out = ["# \(header.title.isEmpty ? header.sessionId : header.title)", ""]
        out.append(([header.agent, header.machine, header.folder, header.sessionId].compactMap { $0 }.filter { !$0.isEmpty })
            .joined(separator: " · "))
        if header.partial { out += ["", "_Earlier turns were not loaded, and are not in this file._"] }
        for turn in exported(turns) {
            let when = turn.timestamp.map { " · " + stamp($0) } ?? ""
            if !turn.prompt.isEmpty {
                out += ["", "## \(turn.note ? "Note" : "You")\(when)", "", turn.prompt]
            }
            out += ["", "## \(header.agent)\(turn.prompt.isEmpty ? when : "")"]
            if !turn.reply.isEmpty { out += ["", turn.reply] }
            if !turn.tools.isEmpty {
                out.append("")
                out += turn.tools.map { "- **\($0.name)**" + ($0.summary.isEmpty ? "" : ": `\($0.summary)`") + ($0.isError ? " (failed)" : "") }
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// One JSON object per turn, keys sorted.
    public static func jsonl(_ turns: [Transcript.Turn]) -> String {
        exported(turns).map { turn in
            let object: [String: Any] = [
                "id": turn.id,
                "time": turn.timestamp.map(stamp) ?? NSNull(),
                "prompt": turn.prompt,
                "reply": turn.reply,
                "note": turn.note,
                "ended": turn.ended,
                "tools": turn.tools.map { ["name": $0.name, "summary": $0.summary, "error": $0.isError] as [String: Any] },
            ]
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
            return String(decoding: data, as: UTF8.self) + "\n"
        }
        .joined()
    }

    /// "Fix the build.md": the title without characters a file name can't have.
    public static func fileName(_ title: String, ext: String) -> String {
        let cleaned = title.map { "/\\:*?\"<>|\n\r\t".contains($0) ? " " : $0 }
        let name = String(cleaned).trimmingCharacters(in: .whitespaces).prefix(80)
        return (name.isEmpty ? "transcript" : String(name)) + "." + ext
    }

    private static func exported(_ turns: [Transcript.Turn]) -> [Transcript.Turn] {
        turns.filter { $0.id != Transcript.leadingTurnID }
    }

    /// UTC, the same on every device.
    private static func stamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }
}
