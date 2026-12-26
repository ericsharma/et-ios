import Foundation

/// What the widget shows: the top of Home, in its order (docs/PLAN-focus.md
/// §3.1). The app writes it; the widget never connects to a machine.
public struct HomeSnapshot: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public enum Kind: String, Codable, Sendable {
            /// A Board change to confirm, an agent that asks, work to review.
            case confirm, asks, review
            case working, done

            /// It waits for the owner.
            public var waits: Bool { self != .working && self != .done }
        }

        /// "machine/session", "confirm/3" or "review/12".
        public var id: String
        public var kind: Kind
        public var title: String
        /// Its question, or a finished agent's last words. Not for an agent at
        /// work: its words are old before anybody reads them here.
        public var text: String?
        /// "etd on trigkey".
        public var place: String?
        /// The session a tap opens; nil: the Board.
        public var machine: String?
        public var session: String?
        /// From then on it does not wait any more, also with no news.
        public var until: Date?

        public init(id: String, kind: Kind, title: String, text: String? = nil, place: String? = nil, machine: String? = nil,
                    session: String? = nil, until: Date? = nil) {
            self.id = id
            self.kind = kind
            self.title = title
            self.text = text
            self.place = place
            self.machine = machine
            self.session = session
            self.until = until
        }
    }

    /// When the app last heard from the Logbook and the Board.
    public var updated: Date
    /// Everything that waits, then the first of the rest.
    public var items: [Item]
    public var working: Int
    public var done: Int
    /// Open Board tasks for the owner.
    public var tasks: Int

    /// Rows after the ones that wait: more do not fit the largest widget.
    public static let others = 8

    /// `items`: Home's, in its order.
    public init(updated: Date, items: [Item], tasks: Int) {
        self.updated = updated
        self.items = items.filter(\.kind.waits) + items.filter { !$0.kind.waits }.prefix(Self.others)
        working = items.count { $0.kind == .working }
        done = items.count { $0.kind == .done }
        self.tasks = tasks
    }

    public var waiting: Int { items.count { $0.kind.waits } }

    public var headline: String { Self.headline(waiting: waiting, done: done, working: working) }

    /// Home's heading and the widget's: the most urgent thing first.
    public static func headline(waiting: Int, done: Int, working: Int) -> String {
        if waiting > 0 { return waiting == 1 ? "1 waits for you" : "\(waiting) wait for you" }
        if done > 0 { return "\(done) finished" }
        if working > 0 { return "\(working) working" }
        return "All quiet"
    }

    /// As it is at `date`, if nothing else is heard.
    public func at(_ date: Date) -> HomeSnapshot {
        var then = self
        then.items.removeAll { $0.until.map { $0 <= date } ?? false }
        return then
    }

    /// When it changes with no news.
    public func changes(after date: Date) -> [Date] {
        Set(items.compactMap(\.until)).filter { $0 > date }.sorted()
    }

    /// It says something else than `old`. The same content counts after 5
    /// minutes: the widget shows how old it is.
    public func isNews(after old: HomeSnapshot) -> Bool {
        // A late answer of an older connection.
        guard updated >= old.updated else { return false }
        var same = old
        same.updated = updated
        return same != self || updated.timeIntervalSince(old.updated) >= 5 * 60
    }

    // MARK: - What a tap opens

    public static let home = AppRoute.home.url
    public static let board = AppRoute.board.url

    /// `et://session?machine=…&session=…`.
    public static func session(machine: String, session: String) -> URL {
        AppRoute.session(machine: machine, session: session).url
    }

    /// The whole widget, where rows have no tap of their own: the one thing
    /// that waits, else Home.
    public var url: URL {
        let waiting = items.filter(\.kind.waits)
        return waiting.count == 1 ? waiting[0].url : Self.home
    }
}

extension HomeSnapshot.Item {
    /// Its session; a Confirm or a review its place on the Board.
    public var url: URL {
        if let machine, let session { return HomeSnapshot.session(machine: machine, session: session) }
        // "confirm/3", "review/12" (AgentFeedWidget).
        let id = AppRoute.id(id.split(separator: "/", maxSplits: 1).last.map(String.init))
        switch (kind, id) {
        case (.confirm, let id?): return AppRoute.boardConfirm(id).url
        case (.review, let id?): return AppRoute.boardTask(id).url
        default: return HomeSnapshot.board
        }
    }
}
