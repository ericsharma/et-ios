import Foundation
import Testing
@testable import ETCore

@Suite struct SharePayloadTests {
    private let esc = "\u{1b}"

    @Test func pasteMarkersAndEscapesGo() {
        let text = "\(esc)[200~error: \(esc)[31mfailed\(esc)[0m\(esc)[201~\r\nat \(esc)]8;;https://x\u{7}line 3\(esc)]8;;\u{7}"
        #expect(SharePayload.format(urls: [], text: text) == "error: failed\nat line 3")
    }

    @Test func controlCharactersGoTabsAndNewlinesStay() {
        #expect(SharePayload.format(urls: [], text: "a\u{0}b\u{7}\tc\rd\u{7f}\u{85}e") == "ab\tc\nde")
    }

    @Test func emptyTextIsNothing() {
        #expect(SharePayload.format(urls: [], text: nil) == nil)
        #expect(SharePayload.format(urls: [], text: "  \n\t ") == nil)
        #expect(SharePayload.format(urls: [], text: "\(esc)[200~\(esc)[201~") == nil)
    }

    @Test func linksAreNormalizedAndComeAfterTheText() throws {
        let issue = try #require(URL(string: "HTTPS://GitHub.com/ericsharma/etd/issues/12?x=1#c"))
        #expect(SharePayload.format(urls: [issue], text: "Look at this") ==
            "Look at this\n\nhttps://github.com/ericsharma/etd/issues/12?x=1#c")
        #expect(SharePayload.format(urls: [issue], text: nil) == "https://github.com/ericsharma/etd/issues/12?x=1#c")
    }

    @Test func aLinkThatTheTextHoldsOrTwiceIsAddedOnce() throws {
        let a = try #require(URL(string: "https://example.com/a"))
        let b = try #require(URL(string: "https://Example.com/b"))
        #expect(SharePayload.format(urls: [a, b, a], text: "see https://example.com/a") == "see https://example.com/a\n\nhttps://example.com/b")
    }

    @Test func fileURLsAreNotLinks() {
        #expect(SharePayload.format(urls: [URL(fileURLWithPath: "/tmp/x.png")], text: nil) == nil)
    }

    @Test func aTitleIsTheFirstLineOrTheLinksHostAndPath() {
        #expect(SharePayload.title(of: "  build fails on main  \nmore") == "build fails on main")
        #expect(SharePayload.title(of: "https://www.github.com/ericsharma/etd/issues/12") == "github.com/ericsharma/etd/issues/12")
        #expect(SharePayload.title(of: "https://example.com/") == "example.com")
        let long = String(repeating: "x", count: 200)
        #expect(SharePayload.title(of: long).count == SharePayload.titleLimit)
        #expect(SharePayload.title(of: long).hasSuffix("…"))
    }
}

@Suite struct ShareFailureTests {
    @Test func failuresReadAsSentences() {
        #expect(ShareFailure.text(HostError.notPaired, machine: "trigkey") ==
            "This device isn't paired with trigkey any more. Open E.T. to pair again.")
        #expect(ShareFailure.text(HostError.unreachable("no route"), machine: "trigkey") ==
            "trigkey didn't answer. It may be asleep or offline.")
        #expect(ShareFailure.text(HostError.unreachable("relay timed out"), machine: nil) ==
            "The machine wasn't reached, and its relay didn't help. Try again in a moment.")
        #expect(ShareFailure.text(HostError.closed("Connection closed: reset"), machine: "m") == "The connection to m closed. Try again.")
        #expect(ShareFailure.text(HostError.other("Invalid: 300 bytes; the limit is 200"), machine: "m") ==
            "Too large to send from the share sheet.")
        #expect(ShareFailure.text(CancellationError(), machine: "m") == "Cancelled.")
        #expect(ShareFailure.text(URLError(.notConnectedToInternet), machine: "m") == "This device is offline.")
    }

    @Test func noTypeDump() {
        struct Odd: Error {}
        #expect(ShareFailure.text(Odd(), machine: nil) == "Something went wrong (Odd).")
        #expect(ShareFailure.text(HostError.other(String(repeating: "e", count: 400)), machine: nil).count == 160)
    }
}
