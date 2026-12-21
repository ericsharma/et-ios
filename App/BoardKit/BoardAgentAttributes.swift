import ActivityKit
import Foundation

/// One agent's Live Activity while it works (PLAN-board T6, §6.1). etd
/// starts, updates and ends it by push (`et-notify --activity`); the app
/// never starts one itself. The push payload decodes into this as-is:
/// default Codable, no `Date` (it would decode seconds since 2001), and the
/// type's name is the payload's `attributes-type`.
struct BoardAgentAttributes: ActivityAttributes, Sendable {
    struct ContentState: Codable, Hashable, Sendable {
        /// `working`, `needs-you`, `done` or `idle`; `gone` in the end of an
        /// ended session.
        var state: String
        /// `#21 <title>`, or empty.
        var task: String
        /// Epoch seconds the state began.
        var since: Int
    }

    /// `<machine>/<session>`.
    var agent: String
    var machine: String
    var session: String
    var project: String
}

extension BoardAgentAttributes {
    /// A tap opens the agent's session (`AppModel.receive`).
    var openURL: URL { Self.openURL(machine: machine, session: session) }

    /// `et://session?machine=…&session=…`.
    static func openURL(machine: String, session: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "et"
        parts.host = "session"
        parts.queryItems = [URLQueryItem(name: "machine", value: machine), URLQueryItem(name: "session", value: session)]
        return parts.url ?? BoardSnapshot.openURL
    }

    /// The machine and session an `et://session` link names.
    static func session(from url: URL) -> (machine: String, session: String)? {
        guard url.scheme == "et", url.host == "session",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let machine = items.first(where: { $0.name == "machine" })?.value, !machine.isEmpty,
              let session = items.first(where: { $0.name == "session" })?.value, !session.isEmpty
        else { return nil }
        return (machine, session)
    }
}

extension BoardAgentAttributes.ContentState {
    var sinceDate: Date { Date(timeIntervalSince1970: TimeInterval(since)) }
}
