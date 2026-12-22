import Foundation

/// What an agent's terminal shows, for a page that covers it.
public enum AgentScreen {
    /// A menu with numbered choices (a permission, a plan, a question with
    /// options): text typed now could pick one. The owner's own prompts are
    /// at column 0, a menu's "❯" is not.
    public static func showsMenu(_ lines: [String]) -> Bool {
        let tail = lines.suffix(30).map { line -> Substring in
            // Older versions draw a box around it.
            line.first == "│" ? line.dropFirst() : line[...]
        }
        return tail.indices.contains { i in
            guard tail[i].first == " ", choice(tail[i].drop { $0 == " " }, chosen: true) else { return false }
            return tail[max(0, i - 4)..<min(tail.count, i + 5)].contains { choice($0.drop { $0 == " " }, chosen: false) }
        }
    }

    /// "❯ 1. Yes" or "2. No".
    private static func choice(_ line: Substring, chosen: Bool) -> Bool {
        var rest = line
        if chosen {
            guard let mark = rest.first, "❯›".contains(mark) else { return false }
            rest = rest.dropFirst().drop { $0 == " " }
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        return (1...2).contains(digits.count) && rest.dropFirst(digits.count).hasPrefix(". ")
    }
}
