import Foundation

/// Small helpers for the manymux Machines screen (PLAN-manymux §4 B3).
public enum Manymux {
    /// "now", "45s", "12m", "3h", "2d": time since a session's last output.
    public static func idleLabel(seconds: Int) -> String {
        switch seconds {
        case ..<5: "now"
        case ..<60: "\(seconds)s"
        case ..<3600: "\(seconds / 60)m"
        case ..<86400: "\(seconds / 3600)h"
        default: "\(seconds / 86400)d"
        }
    }

    /// Splits a typed command into arguments, as a shell would for plain
    /// words and quotes: `vim "my file"` → ["vim", "my file"]. No
    /// variables, globs or escapes beyond `\` before a character.
    public static func splitCommand(_ text: String) -> [String] {
        var args: [String] = []
        var current = ""
        var inWord = false
        var quote: Character?
        var escaped = false
        for c in text {
            if escaped {
                current.append(c)
                escaped = false
            } else if c == "\\" && quote != "'" {
                escaped = true
                inWord = true
            } else if let q = quote {
                if c == q { quote = nil } else { current.append(c) }
            } else if c == "'" || c == "\"" {
                quote = c
                inWord = true
            } else if c.isWhitespace {
                if inWord { args.append(current) }
                current = ""
                inWord = false
            } else {
                current.append(c)
                inWord = true
            }
        }
        if inWord { args.append(current) }
        return args
    }

    /// The program's name in a session's command line, for key-row presets:
    /// "/usr/bin/claude --resume" → "claude".
    public static func programName(_ command: String) -> String {
        let first = splitCommand(command).first ?? command
        return first.split(separator: "/").last.map(String.init) ?? first
    }

    /// A new session name as the machine keeps it (manymux's `sanitize`):
    /// "my shell" → "my-shell".
    public static func sessionName(_ typed: String) -> String {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines).map { $0.isWhitespace ? "-" : $0 }
        return String(name.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }.prefix(64))
    }

    /// A terminal title without the status glyph an agent puts first:
    /// "✳ Fleet health check" → "Fleet health check" (Claude Code's ✳, ◐,
    /// ⠂ and friends). The title itself if nothing is left.
    public static func cleanTitle(_ title: String) -> String {
        let glyphs: [ClosedRange<UInt32>] = [0x2190...0x2BFF, 0x1F300...0x1FAFF]
        let rest = title.unicodeScalars.drop { scalar in
            scalar.properties.isWhitespace || scalar.value == 0xFE0F
                || glyphs.contains { $0.contains(scalar.value) }
        }
        let cleaned = String(String.UnicodeScalarView(rest))
        return cleaned.isEmpty ? title : cleaned
    }
}

/// `mm checkpoint show` on the hub: what a restore would put back.
public struct MmCheckpoint: Equatable, Sendable {
    public struct Saved: Equatable, Sendable {
        /// A bare name on the hub, "machine/name" elsewhere.
        public var target: String
        /// What it runs, its first line: "a login shell", "claude --continue".
        public var command: String
    }

    /// "3m": how long ago it was saved.
    public var savedAgo: String
    public var sessions: [Saved]
    public var targets: [String] { sessions.map(\.target) }

    /// First line "6 sessions, saved 3m ago", then per session its target,
    /// what it runs and " in <cwd>"; then, indented and shell-quoted, the
    /// command a restore starts. An argument with newlines (a prompt)
    /// spreads both over several lines, so a session ends at its " in /…"
    /// line and where its quoted command closes. nil for "nothing has been
    /// checkpointed", or when the count on the first line doesn't match.
    public init?(show output: String) {
        let lines = Self.stripANSI(output).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, let saved = first.range(of: ", saved "), first.hasSuffix(" ago"),
              let count = Int(first.prefix(while: \.isNumber)) else { return nil }
        savedAgo = String(first[saved.upperBound...].dropLast(4))
        sessions = []
        var i = 1
        while i < lines.count {
            let line = lines[i]
            guard let c = line.first, !c.isWhitespace else { i += 1; continue }
            let target = String(line.prefix { $0 != " " })
            let what = Self.command(String(line.dropFirst(target.count)), more: !Self.hasCwd(line))
            if !Self.hasCwd(line) {
                // The quoted command starts with sh's wrapper; a prompt line
                // can say " in /…" too.
                let rest = lines[(i + 1)...]
                if let exec = rest.firstIndex(where: { $0.hasPrefix("  exec ") }) {
                    i = exec - 1
                } else {
                    while !Self.hasCwd(lines[i]), i + 1 < lines.count { i += 1 }
                }
            }
            i += 1
            if i < lines.count, lines[i].first?.isWhitespace == true {
                var open: Character?
                repeat {
                    open = Self.quote(after: lines[i], open: open)
                    i += 1
                } while open != nil && i < lines.count
            }
            sessions.append(Saved(target: target, command: what))
        }
        guard sessions.count == count else { return nil }
    }

    /// The saved sessions not in `running` (targets spelled the same way).
    public func missing(running: Set<String>) -> [Saved] {
        sessions.filter { !running.contains($0.target) }
    }

    private static func hasCwd(_ line: String) -> Bool {
        line.range(of: " in [/~]", options: .regularExpression) != nil
    }

    /// " @ws /usr/bin/claude --continue in /home/eric" → "claude --continue";
    /// "…" when it goes on past this line.
    private static func command(_ rest: String, more: Bool) -> String {
        var words = rest.split(separator: " ").map(String.init)
        if words.first?.hasPrefix("@") == true { words.removeFirst() }
        if let cwd = words.lastIndex(of: "in"), cwd > 0, words[(cwd + 1)...].first?.first.map({ "/~".contains($0) }) == true {
            words.removeSubrange(cwd...)
        }
        if let program = words.first, program.contains("/") { words[0] = String(program.split(separator: "/").last ?? "") }
        let text = words.joined(separator: " ")
        return more ? text + " …" : text
    }

    /// The quote still open at the end of `line` (sh rules), given the one
    /// open at its start.
    private static func quote(after line: String, open: Character?) -> Character? {
        var open = open
        var escaped = false
        for c in line {
            if escaped { escaped = false; continue }
            switch (open, c) {
            case (nil, "\\"), ("\"", "\\"): escaped = true
            case (nil, "'"), (nil, "\""): open = c
            case ("'", "'"), ("\"", "\""): open = nil
            default: break
            }
        }
        return open
    }

    /// manymux colours only on a terminal; strip escapes anyway.
    public static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
    }
}
