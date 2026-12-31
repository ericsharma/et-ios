import Foundation

/// The Archive's search in what people and agents said (etd's `LogSearch`,
/// 0.0.53, Board #445): the pages of hits of one query, the newest turn
/// first. The search in what etd lists about each transcript stays beside
/// it, also when this one fails (an archive before 0.0.53 does not know the
/// request).
public struct ArchiveSearch<Hit: Identifiable & Equatable & Sendable>: Equatable, Sendable where Hit.ID: Sendable {
    /// The query of the hits, as it was asked; "": none.
    public private(set) var query = ""
    public private(set) var hits: [Hit] = []
    /// The cursor of the page after; nil: there is none, or none came yet.
    public private(set) var next: String?
    /// A page is on the way.
    public private(set) var asking = false
    /// The first page came (with no hits, it found nothing).
    public private(set) var answered = false
    /// Why the archive did not search, in a line.
    public private(set) var problem: String?

    public init() {}

    /// A query as it is asked: without the spaces at its ends.
    public static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A new query in the field. True: ask the archive for its first page.
    /// The same query again asks only when the last time failed; an empty
    /// one forgets the hits.
    public mutating func start(_ text: String) -> Bool {
        let query = Self.normalized(text)
        if query == self.query, !query.isEmpty, problem == nil { return false }
        self = Self()
        self.query = query
        if query.isEmpty { return false }
        asking = true
        return true
    }

    /// The page after the hits. True: ask the archive for `next`.
    public mutating func more() -> Bool {
        guard next != nil, !asking, problem == nil else { return false }
        asking = true
        return true
    }

    /// A page of `query` from `cursor` came. Of an earlier query: it goes.
    /// A hit that is there already keeps its place.
    public mutating func received(query: String, cursor: String?, hits page: [Hit], next: String?) {
        guard query == self.query, asking, cursor == (answered ? self.next : nil) else { return }
        let seen = Set(hits.map(\.id))
        hits += page.filter { !seen.contains($0.id) }
        self.next = next
        asking = false
        answered = true
    }

    /// The archive answered an error for `query`. The hits that came stay.
    public mutating func failed(query: String, error text: String) {
        guard query == self.query, asking else { return }
        asking = false
        problem = Self.problem(text)
    }

    /// What the Archive says when its search in the text fails.
    public static func problem(_ text: String) -> String {
        text.contains("does not know") || text.contains("unknown variant")
            ? "Search in what was said needs etd 0.0.53 or newer on the archive machine"
            : "Search in what was said failed: \(text)"
    }

    /// Where a snippet has a word of `query`, or a word that starts with
    /// it, as etd finds them (FTS5 `unicode61 remove_diacritics`): at the
    /// start of a word, in any case, with or without accents.
    public static func marks(in text: String, query: String) -> [Range<String.Index>] {
        let words = query.split { !$0.isLetter && !$0.isNumber }
        var found: [Range<String.Index>] = []
        for word in words {
            var from = text.startIndex
            while let range = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                let startsWord = range.lowerBound == text.startIndex || {
                    let before = text[text.index(before: range.lowerBound)]
                    return !before.isLetter && !before.isNumber
                }()
                if startsWord { found.append(range) }
                from = range.upperBound
            }
        }
        // In order, and one range where two overlap ("re" in "relay" for "relay re").
        var merged: [Range<String.Index>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}
