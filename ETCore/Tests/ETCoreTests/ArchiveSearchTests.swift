import Foundation
import Testing
@testable import ETCore

/// A mutating call cannot be inside #expect: its answer is a constant first.
@Suite struct ArchiveSearchTests {
    struct Hit: Identifiable, Equatable, Sendable {
        var id: String
    }

    private func hits(_ ids: String...) -> [Hit] { ids.map(Hit.init) }

    @Test func pagesComeInOrderUntilTheLast() {
        var search = ArchiveSearch<Hit>()
        let asks = search.start("  relay port ")
        #expect(asks && search.query == "relay port" && search.asking && !search.answered)
        search.received(query: "relay port", cursor: nil, hits: hits("a", "b"), next: "c1")
        #expect(search.hits.map(\.id) == ["a", "b"] && search.next == "c1" && !search.asking && search.answered)
        let asksMore = search.more()
        // A second tap while the page is on the way asks nothing.
        let asksTwice = search.more()
        #expect(asksMore && !asksTwice)
        // A hit that is there already (a new turn came meanwhile) keeps its place.
        search.received(query: "relay port", cursor: "c1", hits: hits("b", "c"), next: nil)
        #expect(search.hits.map(\.id) == ["a", "b", "c"] && search.next == nil)
        let asksAfterTheLast = search.more()
        #expect(!asksAfterTheLast)
    }

    /// The owner types on while the archive searches: what an earlier
    /// query finds comes late and goes.
    @Test func anAnswerToAnEarlierQueryGoes() {
        var search = ArchiveSearch<Hit>()
        _ = search.start("rel")
        let asks = search.start("relay")
        #expect(asks)
        search.received(query: "rel", cursor: nil, hits: hits("old"), next: "x")
        #expect(search.hits.isEmpty && search.asking)
        search.failed(query: "rel", error: "timed out")
        #expect(search.problem == nil && search.asking)
        search.received(query: "relay", cursor: nil, hits: hits("new"), next: nil)
        #expect(search.hits.map(\.id) == ["new"])
        // A page of a cursor that was not asked for goes too.
        search.received(query: "relay", cursor: "x", hits: hits("other"), next: nil)
        #expect(search.hits.map(\.id) == ["new"])
    }

    @Test func theSameQueryAsksAgainOnlyAfterAFailure() {
        var search = ArchiveSearch<Hit>()
        _ = search.start("relay")
        search.received(query: "relay", cursor: nil, hits: hits("a"), next: nil)
        // The field comes back (another place and the Archive again).
        let asksAgain = search.start("relay ")
        #expect(!asksAgain && search.hits.map(\.id) == ["a"])
        _ = search.start("relay x")
        search.failed(query: "relay x", error: "the connection closed")
        #expect(search.problem == "Search in what was said failed: the connection closed")
        let asksAfterAFailure = search.start("relay x")
        #expect(asksAfterAFailure && search.problem == nil && search.asking)
        // Empty: nothing to ask, and the hits go.
        let asksForNothing = search.start("  ")
        #expect(!asksForNothing && search.query.isEmpty && search.hits.isEmpty && !search.asking)
    }

    /// An archive before 0.0.53 does not know `LogSearch`.
    @Test func anOlderArchiveSaysWhichEtdItNeeds() {
        var search = ArchiveSearch<Hit>()
        _ = search.start("relay")
        search.failed(query: "relay", error: "this etd does not know this request")
        #expect(search.problem == "Search in what was said needs etd 0.0.53 or newer on the archive machine")
        let asksMore = search.more()
        #expect(search.hits.isEmpty && !search.asking && !asksMore)
        #expect(ArchiveSearch<Hit>.problem("unknown variant `LogSearch`") == search.problem)
    }

    /// A later page that fails keeps the hits that came.
    @Test func aFailedPageKeepsTheHits() {
        var search = ArchiveSearch<Hit>()
        _ = search.start("relay")
        search.received(query: "relay", cursor: nil, hits: hits("a"), next: "c1")
        _ = search.more()
        search.failed(query: "relay", error: "timed out")
        let asksMore = search.more()
        #expect(search.hits.map(\.id) == ["a"] && search.problem != nil && !asksMore)
    }

    private func marked(_ text: String, _ query: String) -> [String] {
        ArchiveSearch<Hit>.marks(in: text, query: query).map { String(text[$0]) }
    }

    /// As etd finds them: a word or the start of one, in any case, with or
    /// without accents; never inside a word.
    @Test func theSnippetMarksTheWordsFound() {
        #expect(marked("The relay test fails because the port is taken.", "relay port") == ["relay", "port"])
        #expect(marked("Why does the Relay stop? relaying", "rel") == ["Rel", "rel"])
        #expect(marked("the needle is here é, and the café", "cafe e") == ["é", "café"])
        #expect(marked("unrelated and prelay", "relay") == [])
        #expect(marked("relay-port", "relay re") == ["relay"])
        #expect(marked("a \"quoted\" word", "\"quoted\"") == ["quoted"])
        #expect(marked("nothing", "  ") == [])
    }
}
