import Foundation

/// One block of an agent's reply, ready to draw (PLAN-focus §3.3).
public struct MarkdownBlock: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text(AttributedString)
        case heading(Int, AttributedString)
        case code(String, language: String?)
        /// The first row is the header. Every row has the same number of cells.
        case table([[AttributedString]])
        case rule
    }

    public var kind: Kind
    /// How many lists it is in; 0 outside a list.
    public var depth: Int
    /// "•" or "3." on the first block of a list item.
    public var marker: String?
    public var quoted: Bool

    public init(_ kind: Kind, depth: Int = 0, marker: String? = nil, quoted: Bool = false) {
        self.kind = kind
        self.depth = depth
        self.marker = marker
        self.quoted = quoted
    }
}

/// Foundation parses the Markdown (CommonMark and tables); SwiftUI's Text
/// draws only the marks inside a line, so the blocks are taken apart here.
public enum Markdown {
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: text, options: options), !parsed.characters.isEmpty || text.isEmpty else {
            return [MarkdownBlock(.text(AttributedString(text)))]
        }
        var blocks: [MarkdownBlock] = []
        /// The block that is being read, by its innermost part's identity.
        var open: Int?
        var items: Set<Int> = []
        /// (row, column) of the open table's last cell.
        var cell = (row: 0, column: 0)

        for run in parsed.runs {
            let parts = run.presentationIntent?.components ?? []
            let table = parts.first { if case .table = $0.kind { true } else { false } }
            let id = (table ?? parts.first)?.identity ?? -1
            let words = inline(parsed[run.range], run.inlinePresentationIntent)
            if open != id {
                open = id
                blocks.append(start(parts, table: table, items: &items))
                cell = (-1, 0)
            }
            let last = blocks.count - 1
            switch blocks[last].kind {
            case .text(let old): blocks[last].kind = .text(old + words)
            case .heading(let level, let old): blocks[last].kind = .heading(level, old + words)
            case .code(let old, let language): blocks[last].kind = .code(old + String(words.characters), language: language)
            case .rule: break
            case .table(var rows):
                let at = place(parts)
                if at.row != cell.row { rows.append([]) }
                // An empty cell has no run.
                while rows[rows.count - 1].count <= at.column { rows[rows.count - 1].append(AttributedString()) }
                rows[rows.count - 1][at.column] += words
                cell = at
                blocks[last].kind = .table(rows)
            }
        }
        return blocks.compactMap(finished)
    }

    private static func start(_ parts: [PresentationIntent.IntentType], table: PresentationIntent.IntentType?,
                              items: inout Set<Int>) -> MarkdownBlock {
        var block = MarkdownBlock(.text(AttributedString()))
        for (i, part) in parts.enumerated() {
            switch part.kind {
            case .header(let level): block.kind = .heading(level, AttributedString())
            case .codeBlock(let hint): block.kind = .code("", language: hint.flatMap { $0.isEmpty ? nil : $0 })
            case .thematicBreak: block.kind = .rule
            case .blockQuote: block.quoted = true
            case .listItem(let ordinal):
                block.depth += 1
                // Innermost first: only that item's marker belongs here.
                guard block.depth == 1, items.insert(part.identity).inserted else { continue }
                let ordered = parts[(i + 1)...].first.map { if case .orderedList = $0.kind { true } else { false } } ?? false
                block.marker = ordered ? "\(ordinal)." : "•"
            default: break
            }
        }
        if table != nil { block.kind = .table([]) }
        return block
    }

    /// Header: row 0.
    private static func place(_ parts: [PresentationIntent.IntentType]) -> (row: Int, column: Int) {
        var at = (row: 0, column: 0)
        for part in parts {
            switch part.kind {
            case .tableCell(let column): at.column = column
            case .tableRow(let row): at.row = row + 1
            default: break
            }
        }
        return at
    }

    /// The run without block marks. A line break in the source stays one, as
    /// in the terminal.
    private static func inline(_ run: AttributedSubstring, _ intent: InlinePresentationIntent?) -> AttributedString {
        if let intent, intent.contains(.softBreak) || intent.contains(.lineBreak) { return AttributedString("\n") }
        var words = AttributedString(run)
        words.presentationIntent = nil
        return words
    }

    private static func finished(_ block: MarkdownBlock) -> MarkdownBlock? {
        var block = block
        switch block.kind {
        case .text(let words):
            if words.characters.isEmpty, block.marker == nil { return nil }
            block.kind = .text(linked(words))
        case .code(let code, let language):
            block.kind = .code(code.hasSuffix("\n") ? String(code.dropLast()) : code, language: language)
        case .table(var rows):
            let width = rows.map(\.count).max() ?? 0
            for i in rows.indices {
                rows[i] = rows[i].map(linked) + Array(repeating: AttributedString(), count: width - rows[i].count)
            }
            block.kind = .table(rows)
        case .heading, .rule: break
        }
        return block
    }

    /// Bare web addresses open too.
    private static func linked(_ words: AttributedString) -> AttributedString {
        let plain = String(words.characters)
        guard plain.contains("://"), let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return words }
        var words = words
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme), let range = Range(match.range, in: plain) else { continue }
            let from = words.characters.index(words.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let to = words.characters.index(from, offsetBy: plain.distance(from: range.lowerBound, to: range.upperBound))
            if words[from..<to].runs.allSatisfy({ $0.link == nil }) { words[from..<to].link = url }
        }
        return words
    }
}
