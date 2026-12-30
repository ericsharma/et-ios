import Foundation
import Testing
@testable import ETCore

/// No updater without the owner's appcast and key (plans/007 STOP).
@Suite struct UpdateFeedTests {
    static let key = Data(repeating: 7, count: 32).base64EncodedString()

    @Test func notSetUp() {
        #expect(UpdateFeed.problem(feed: nil, publicKey: nil) == "Updates are not set up in this build.")
        #expect(UpdateFeed.problem(feed: "", publicKey: " ") == "Updates are not set up in this build.")
        // Info.plist with the build settings left unexpanded.
        #expect(UpdateFeed.problem(feed: "$(ET_SPARKLE_FEED_URL)", publicKey: "$(ET_SPARKLE_PUBLIC_KEY)") == "Updates are not set up in this build.")
    }

    @Test func httpsOnly() {
        #expect(UpdateFeed.problem(feed: "http://updates.example/appcast.xml", publicKey: Self.key) == "The update feed must be an https address.")
        #expect(UpdateFeed.problem(feed: "", publicKey: Self.key) == "The update feed must be an https address.")
        #expect(UpdateFeed.problem(feed: "appcast.xml", publicKey: Self.key) == "The update feed must be an https address.")
    }

    @Test func anEdDSAKey() {
        let feed = "https://updates.example/appcast.xml"
        #expect(UpdateFeed.problem(feed: feed, publicKey: "") == "The update key is not an EdDSA public key.")
        #expect(UpdateFeed.problem(feed: feed, publicKey: Data(count: 16).base64EncodedString()) == "The update key is not an EdDSA public key.")
        #expect(UpdateFeed.problem(feed: feed, publicKey: "not base64!") == "The update key is not an EdDSA public key.")
        #expect(UpdateFeed.problem(feed: feed, publicKey: Self.key) == nil)
    }
}
