import Foundation

/// A delivery's changes as files and hunks (docs/PLAN-review.md §4): the
/// `diff` of etd's `changes` reply, which is `git diff -M -U3 --no-color`.
/// Lines it does not know are skipped, so a cut diff parses up to the cut.
public enum UnifiedDiff {
    public static func parse(_ text: String) -> [DiffFile] {
        var files: [DiffFile] = []
        var file: DiffFile?
        var hunk: DiffHunk?
        var old = 0, new = 0

        func endHunk() {
            if let done = hunk { file?.hunks.append(done) }
            hunk = nil
        }
        func endFile() {
            endHunk()
            if let done = file { files.append(done) }
            file = nil
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("diff --git ") {
                endFile()
                let (a, b) = headerPaths(String(line.dropFirst(11)))
                file = DiffFile(path: b ?? a ?? "", oldPath: a)
                continue
            }
            guard file != nil else { continue }
            if hunk != nil, let kind = DiffLine.Kind(marker: line.first) {
                let body = String(line.dropFirst())
                var next = DiffLine(id: hunk!.lines.count, kind: kind, text: body)
                switch kind {
                case .context: (next.old, next.new) = (old, new); old += 1; new += 1
                case .removed: next.old = old; old += 1
                case .added: next.new = new; new += 1
                case .note: break
                }
                hunk!.lines.append(next)
                continue
            }
            if line.hasPrefix("@@ "), let header = HunkHeader(line) {
                endHunk()
                hunk = DiffHunk(id: file!.hunks.count, oldStart: header.oldStart, oldCount: header.oldCount,
                                newStart: header.newStart, newCount: header.newCount, section: header.section)
                (old, new) = (header.oldStart, header.newStart)
                continue
            }
            // The extended header, before the first hunk.
            endHunk()
            if line.hasPrefix("--- ") {
                if let path = side(line.dropFirst(4), prefix: "a/") { file!.oldPath = path } else { file!.change = .added }
            } else if line.hasPrefix("+++ ") {
                if let path = side(line.dropFirst(4), prefix: "b/") { file!.path = path } else { file!.change = .deleted }
            } else if line.hasPrefix("new file mode") {
                file!.change = .added
            } else if line.hasPrefix("deleted file mode") {
                file!.change = .deleted
            } else if line.hasPrefix("rename from ") {
                file!.oldPath = unquote(String(line.dropFirst(12)))
                file!.change = .renamed
            } else if line.hasPrefix("rename to ") {
                file!.path = unquote(String(line.dropFirst(10)))
                file!.change = .renamed
            } else if line.hasPrefix("copy from ") {
                file!.oldPath = unquote(String(line.dropFirst(10)))
            } else if line.hasPrefix("copy to ") {
                file!.path = unquote(String(line.dropFirst(8)))
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                file!.binary = true
            }
        }
        endFile()
        // A deleted file's name is its old one; one that is not renamed has one name.
        return files.map { file in
            var file = file
            if file.change == .deleted, let old = file.oldPath { file.path = old }
            if file.change != .renamed { file.oldPath = nil }
            return file
        }
    }

    /// `a/x b/y` of `diff --git`: exact for quoted names and for names
    /// without ` b/`; else the split in the middle, as both are equal then.
    static func headerPaths(_ rest: String) -> (String?, String?) {
        if rest.hasPrefix("\"") {
            let (a, after) = quoted(rest)
            let b = after.drop { $0 == " " }
            return (strip(a, "a/"), strip(b.hasPrefix("\"") ? quoted(String(b)).0 : String(b), "b/"))
        }
        let parts = rest.components(separatedBy: " b/")
        guard parts.count >= 2 else { return (strip(rest, "a/"), nil) }
        let half = parts.count / 2
        let a = parts[..<half].joined(separator: " b/")
        let b = parts[half...].joined(separator: " b/")
        return (strip(a, "a/"), b)
    }

    /// The path of a `---` / `+++` line; nil for `/dev/null`.
    private static func side(_ rest: Substring, prefix: String) -> String? {
        var path = unquote(String(rest))
        // GNU-style: a tab, then a date. Git adds a tab after a name with a space.
        if let tab = path.firstIndex(of: "\t") { path = String(path[..<tab]) }
        guard path != "/dev/null" else { return nil }
        return strip(path, prefix)
    }

    private static func strip(_ path: String, _ prefix: String) -> String {
        path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// A name as git writes it: in quotes with C escapes (`\303\251`) when
    /// it has a quote, a backslash, a control or a non-ASCII character.
    static func unquote(_ name: String) -> String {
        name.hasPrefix("\"") ? quoted(name).0 : name
    }

    /// The quoted name at the start of `text`, and what follows it.
    private static func quoted(_ text: String) -> (String, String) {
        var bytes: [UInt8] = []
        var chars = Array(text.utf8).dropFirst()
        while let c = chars.popFirst() {
            switch c {
            case UInt8(ascii: "\""):
                return (String(decoding: bytes, as: UTF8.self), String(decoding: chars, as: UTF8.self))
            case UInt8(ascii: "\\"):
                guard let e = chars.popFirst() else { break }
                switch e {
                case UInt8(ascii: "n"): bytes.append(10)
                case UInt8(ascii: "t"): bytes.append(9)
                case UInt8(ascii: "0")...UInt8(ascii: "7"):
                    var value = Int(e - UInt8(ascii: "0"))
                    for _ in 0..<2 {
                        guard let d = chars.first, (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(d) else { break }
                        value = value * 8 + Int(d - UInt8(ascii: "0"))
                        chars = chars.dropFirst()
                    }
                    bytes.append(UInt8(truncatingIfNeeded: value))
                default: bytes.append(e)
                }
            default: bytes.append(c)
            }
        }
        return (String(decoding: bytes, as: UTF8.self), "")
    }
}

public struct DiffFile: Hashable, Sendable {
    public enum Change: Sendable { case modified, added, deleted, renamed }

    /// The name after the change; a deleted file's old name.
    public var path: String
    /// The name before a rename; nil for every other change.
    public var oldPath: String?
    public var change: Change = .modified
    public var binary = false
    public var hunks: [DiffHunk] = []

    public init(path: String, oldPath: String? = nil, change: Change = .modified, binary: Bool = false, hunks: [DiffHunk] = []) {
        self.path = path
        self.oldPath = oldPath
        self.change = change
        self.binary = binary
        self.hunks = hunks
    }
}

public struct DiffHunk: Hashable, Sendable, Identifiable {
    /// Its place in the file.
    public var id: Int
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    /// The function or heading git found above it, or empty.
    public var section: String
    public var lines: [DiffLine] = []

    /// `@@ -12,7 +12,8 @@` as a reader says it: "12–19" of the new file, or of
    /// the old one when the hunk only removes.
    public var place: String {
        newCount > 0 ? DiffQuote.range(newStart, newCount) : DiffQuote.range(oldStart, oldCount) + " (before)"
    }
}

public struct DiffLine: Hashable, Sendable, Identifiable {
    public enum Kind: Sendable {
        case context, added, removed
        /// `\ No newline at end of file`.
        case note

        init?(marker: Character?) {
            switch marker {
            case " ": self = .context
            case "+": self = .added
            case "-": self = .removed
            case "\\": self = .note
            default: return nil
            }
        }

        var marker: String {
            switch self {
            case .context: " "
            case .added: "+"
            case .removed: "-"
            case .note: "\\"
            }
        }
    }

    /// Its place in the hunk.
    public var id: Int
    public var kind: Kind
    public var text: String
    /// Its number in the file before and after; nil on the side it is not on.
    public var old: Int?
    public var new: Int?

    public init(id: Int, kind: Kind, text: String, old: Int? = nil, new: Int? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.old = old
        self.new = new
    }
}

private struct HunkHeader {
    var oldStart = 0, oldCount = 1, newStart = 0, newCount = 1
    var section = ""

    /// `@@ -12,7 +12,8 @@ func f() {`; a count left out is 1.
    init?(_ line: String) {
        let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
        guard parts.count >= 4, parts[0] == "@@", parts[3] == "@@",
              parts[1].hasPrefix("-"), parts[2].hasPrefix("+"),
              case let (os, oc)? = Self.range(parts[1].dropFirst()), case let (ns, nc)? = Self.range(parts[2].dropFirst())
        else { return nil }
        (oldStart, oldCount, newStart, newCount) = (os, oc, ns, nc)
        section = parts.count > 4 ? String(parts[4]) : ""
    }

    private static func range(_ text: Substring) -> (Int, Int)? {
        let numbers = text.split(separator: ",", omittingEmptySubsequences: false)
        guard let start = Int(numbers[0]) else { return nil }
        guard numbers.count > 1 else { return (start, 1) }
        guard numbers.count == 2, let count = Int(numbers[1]) else { return nil }
        return (start, count)
    }
}

/// What a tap on a hunk or a line puts into the Revise draft: where it is,
/// then its lines quoted, so the agent finds the place and the owner's words
/// follow it (docs/PLAN-review.md §4).
public enum DiffQuote {
    /// A quote shows at most this many lines of a hunk.
    public static let maxLines = 20

    /// `App/A.swift:12-19`, then the hunk's lines.
    public static func hunk(_ hunk: DiffHunk, in file: DiffFile) -> String {
        let lines = hunk.lines.filter { $0.kind != .note }
        var quoted = lines.prefix(maxLines).map(quote)
        if lines.count > maxLines { quoted.append("> … \(lines.count - maxLines) more lines") }
        return (["\(file.path):\(hunk.place)"] + quoted).joined(separator: "\n")
    }

    /// `App/A.swift:14`, then that line. A removed line has the number it had.
    public static func line(_ line: DiffLine, in file: DiffFile) -> String {
        let place = line.new.map { "\($0)" } ?? line.old.map { "\($0) (before)" } ?? "?"
        return "\(file.path):\(place)\n" + quote(line)
    }

    /// The draft with `quote` at its end, a blank line before it, and a new
    /// line after it for the owner's words.
    public static func adding(_ quote: String, to draft: String) -> String {
        var draft = draft
        while draft.last?.isWhitespace == true { draft.removeLast() }
        return (draft.isEmpty ? "" : draft + "\n\n") + quote + "\n"
    }

    /// "12" for one line, "12-19" for more.
    static func range(_ start: Int, _ count: Int) -> String {
        count <= 1 ? "\(start)" : "\(start)-\(start + count - 1)"
    }

    private static func quote(_ line: DiffLine) -> String {
        var text = line.kind.marker + line.text
        while text.last?.isWhitespace == true { text.removeLast() }
        return "> " + text
    }
}
