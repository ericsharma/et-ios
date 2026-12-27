import Foundation

// The other agents' transcripts are read by etd's own reader (et-link's
// `LogReader`, SharedTurns.swift), since et-ios 010. Here only what tells them
// apart while the Logbook has not said whose they are.
extension Transcript {
    /// The agent whose lines these are, when the Logbook doesn't say:
    /// Claude Code, unless a line has another one's shape.
    public static func agent(of lines: [String]) -> String {
        for line in lines.prefix(200) {
            guard let data = line.data(using: .utf8),
                  let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if entry["step_index"] != nil { return "antigravity" }
            if (entry["params"] as? [String: Any])?["update"] != nil { return "grok" }
            if entry["payload"] != nil { return "codex" }
            // Pi's session format 3: a header, then entries with `parentId`.
            if entry["parentId"] != nil || entry["type"] as? String == "session" && entry["version"] != nil { return "pi" }
            if entry["message"] != nil || entry["uuid"] != nil { return "claude" }
            if entry["projectHash"] != nil || entry["$set"] != nil { return "gemini" }
            if entry["content"] != nil, ["user", "gemini", "info"].contains(entry["type"] as? String) { return "gemini" }
        }
        return "claude"
    }
}
