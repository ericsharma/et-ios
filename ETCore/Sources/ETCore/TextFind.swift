import Foundation

/// Find (⌘F, plans/008): the matches of a query in a list of texts (the
/// blocks of a page, the steps of a conversation, one frozen screen), which
/// one is current, and a line around it. Case and accents do not count.
public struct TextFind: Equatable, Sendable {
    /// One match: which text, and where in it (UTF-16, as `NSString`,
    /// `UITextView` and `NSRange` count).
    public struct Match: Equatable, Hashable, Sendable {
        public let text: Int
        public let location: Int
        public let length: Int

        public init(text: Int, location: Int, length: Int) {
            self.text = text
            self.location = location
            self.length = length
        }

        public var range: NSRange { NSRange(location: location, length: length) }
    }

    /// Where the first current match is: the first one (a page read from the
    /// top), or the last one (a terminal, whose news is at the end).
    public enum Start: Sendable {
        case first, last
    }

    /// More matches than this are not counted (a single letter in a long
    /// scrollback).
    public static let limit = 5000

    public let query: String
    public let wholeWords: Bool
    public let matches: [Match]
    /// There were more than `limit`.
    public let capped: Bool
    /// Its index in `matches`; nil: no match.
    public private(set) var current: Int?

    public init(_ query: String, in texts: [String], wholeWords: Bool = false, start: Start = .first) {
        self.query = query
        self.wholeWords = wholeWords
        var matches: [Match] = []
        var capped = false
        for (i, text) in texts.enumerated() where !capped {
            for range in Self.ranges(of: query, in: text, wholeWords: wholeWords) {
                guard matches.count < Self.limit else {
                    capped = true
                    break
                }
                matches.append(Match(text: i, location: range.location, length: range.length))
            }
        }
        self.matches = matches
        self.capped = capped
        current = matches.isEmpty ? nil : start == .first ? 0 : matches.count - 1
    }

    /// No query, no matches.
    public static let none = TextFind("", in: [])

    public var currentMatch: Match? { current.map { matches[$0] } }

    /// The texts with a match, in order, each once.
    public var texts: [Int] {
        var seen = Set<Int>()
        return matches.compactMap { seen.insert($0.text).inserted ? $0.text : nil }
    }

    /// The next match; after the last, the first.
    public mutating func next() {
        guard let current else { return }
        self.current = (current + 1) % matches.count
    }

    /// The match before; before the first, the last.
    public mutating func previous() {
        guard let current else { return }
        self.current = (current - 1 + matches.count) % matches.count
    }

    /// The first match in text `text` or in a later one; past the end, the
    /// first match. For a list the reader scrolled.
    public mutating func select(from text: Int) {
        guard !matches.isEmpty else { return }
        current = matches.firstIndex { $0.text >= text } ?? 0
    }

    /// "3 of 12" for the bar; "No matches"; "" before anything is typed.
    public var position: String {
        guard !query.isEmpty else { return "" }
        guard let current else { return "No matches" }
        return "\(current + 1) of \(matches.count)\(capped ? "+" : "")"
    }

    /// Every match of `query` in `text`, in order, none overlapping.
    /// `wholeWords`: only where no letter, digit or `_` is right before or
    /// after it.
    public static func ranges(of query: String, in text: String, wholeWords: Bool = false) -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let ns = text as NSString
        var found: [NSRange] = []
        var from = 0
        while from < ns.length {
            let range = ns.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                 range: NSRange(location: from, length: ns.length - from))
            guard range.location != NSNotFound, range.length > 0 else { break }
            let counts = !wholeWords || isWord(range, in: ns)
            if counts { found.append(range) }
            // Not a word: "cat" in "concat cat" is looked for again right after.
            from = counts ? NSMaxRange(range) : NSMaxRange(ns.rangeOfComposedCharacterSequence(at: range.location))
        }
        return found
    }

    private static func isWord(_ range: NSRange, in ns: NSString) -> Bool {
        func wordy(_ at: Int) -> Bool {
            guard at >= 0, at < ns.length else { return false }
            let character = ns.substring(with: ns.rangeOfComposedCharacterSequence(at: at))
            return character.unicodeScalars.first.map { $0 == "_" || CharacterSet.alphanumerics.contains($0) } ?? false
        }
        return !wordy(range.location - 1) && !wordy(NSMaxRange(range))
    }

    /// The line around a match, at most about `width` characters, cut with
    /// "…" where it goes on.
    public static func snippet(_ match: Match, in text: String, width: Int = 60) -> String {
        let ns = text as NSString
        guard NSMaxRange(match.range) <= ns.length else { return "" }
        let line = ns.lineRange(for: match.range)
        var lineEnd = NSMaxRange(line)
        while lineEnd > NSMaxRange(match.range), let scalar = UnicodeScalar(ns.character(at: lineEnd - 1)),
              CharacterSet.newlines.contains(scalar) { lineEnd -= 1 }
        var start = line.location, end = lineEnd
        if end - start > width {
            let room = max(width - match.length, 0)
            let before = min(match.location - start, room / 3)
            start = match.location - before
            end = min(end, NSMaxRange(match.range) + room - before)
        }
        let cut = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        let words = ns.substring(with: cut).trimmingCharacters(in: .whitespaces)
        return (cut.location > line.location ? "…" : "") + words + (NSMaxRange(cut) < lineEnd ? "…" : "")
    }
}
