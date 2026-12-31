import Foundation

/// "Since you left" (Board #351): for someone back on another device, what
/// happened in each project since they last read it there: questions that
/// wait, failed checks, decisions and delivered work, each linked to its
/// task or session. A question stays until it is answered, whatever was read;
/// the rest goes once the project is read up to it (`ReadPositions`).
public enum CatchUp {
    public enum Kind: Int, Sendable, Comparable, CaseIterable {
        case question, failedCheck, decision, delivered

        public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Item: Identifiable, Hashable, Sendable {
        /// The same on every refresh and device: `question:12`,
        /// `delivered:12:<at>`, `ask:<message id>`.
        public var id: String
        public var kind: Kind
        /// A repository's folder name; "" for none.
        public var project: String
        /// When it happened, Unix seconds of the Board's or the Logbook's
        /// clock: what a read position compares.
        public var at: UInt64
        public var title: String
        public var detail: String
        /// A tap opens it.
        public var route: AppRoute
        /// Delivered work with a commit: its checks can be asked for.
        public var checkable = false

        public init(id: String, kind: Kind, project: String, at: UInt64, title: String, detail: String, route: AppRoute,
                    checkable: Bool = false) {
            (self.id, self.kind, self.project, self.at, self.title, self.detail, self.route, self.checkable) =
                (id, kind, project, at, title, detail, route, checkable)
        }
    }

    public struct Group: Identifiable, Hashable, Sendable {
        public var project: String
        /// Questions first, the oldest first; then failed checks, decisions
        /// and delivered work, the newest first.
        public var items: [Item]
        /// Not shown: over `CatchUp.most`.
        public var more: Int
        /// Read up to this before; nil: never on any device, so the items
        /// are of the last `CatchUp.window`.
        public var since: UInt64?

        public var id: String { project }
        public var questions: Int { items.filter { $0.kind == .question }.count }
        public var news: Int { items.count - questions + more }
        /// What Read moves the position to: the newest item that is not a
        /// question (its time on the Board's clock, not this device's). Nil:
        /// only questions, which go when they are answered.
        public var readUpTo: UInt64? {
            items.filter { $0.kind != .question }.map(\.at).max().map { max($0, hiddenUpTo ?? 0) }
        }

        /// The newest of those not shown.
        var hiddenUpTo: UInt64?
    }

    /// With no read position, what counts as new: the last 3 days.
    public static let window: UInt64 = 3 * 86400
    /// Never older than this, also after a long time away.
    public static let longest: UInt64 = 14 * 86400
    /// Items shown in a project; the rest is a count.
    public static let most = 12

    // MARK: - Facts

    /// What the catch-up needs of one Board task (the app's `BoardTask`).
    public struct TaskFacts: Sendable {
        public var id: UInt32
        public var title: String
        public var project: String
        public var forYou: Bool
        /// `open`, `doing`, `review`, `done`, `dropped`…
        public var state: String
        /// When it got to `review`, `done` or `dropped`.
        public var stateAt: UInt64?
        public var created: UInt64
        /// It asks the owner with choices to tap (Board #447, #455).
        public var asks: Bool
        /// Its first question's words, or its text's first line.
        public var question: String
        /// It waits for a date (Board #450): not now.
        public var later: Bool
        /// The agent's delivery: when, and what it says it did.
        public var deliveredAt: UInt64?
        public var summary: String
        /// There is a commit to ask the checks of.
        public var hasChanges: Bool
        /// The owner's Accept.
        public var acceptedAt: UInt64?
        /// The last note: who wrote it ("you", an agent), when, the words.
        public var lastNote: (by: String, at: UInt64, text: String)?

        public init(id: UInt32, title: String, project: String, forYou: Bool, state: String, stateAt: UInt64?, created: UInt64,
                    asks: Bool, question: String, later: Bool, deliveredAt: UInt64?, summary: String, hasChanges: Bool,
                    acceptedAt: UInt64?, lastNote: (by: String, at: UInt64, text: String)?) {
            (self.id, self.title, self.project, self.forYou, self.state, self.stateAt, self.created) =
                (id, title, project, forYou, state, stateAt, created)
            (self.asks, self.question, self.later, self.deliveredAt, self.summary, self.hasChanges, self.acceptedAt, self.lastNote) =
                (asks, question, later, deliveredAt, summary, hasChanges, acceptedAt, lastNote)
        }
    }

    /// One task's items: its open question; its delivery, or the agent's
    /// done; the owner's answer, Accept or drop.
    public static func items(_ task: TaskFacts) -> [Item] {
        let title = "#\(task.id) \(task.title)"
        let item = { (id: String, kind: Kind, at: UInt64, detail: String) in
            Item(id: id, kind: kind, project: task.project, at: at, title: title, detail: Self.line(detail), route: .boardTask(task.id))
        }
        let closed = BoardRules.closed.contains(task.state)
        var items: [Item] = []
        if task.forYou, task.asks, !closed, task.state != "review", !task.later {
            items.append(item("question:\(task.id)", .question, task.created, task.question))
        }
        let byOwner = task.lastNote.flatMap { $0.by == "you" ? $0 : nil }
        if let at = task.deliveredAt {
            var delivered = item("delivered:\(task.id):\(at)", .delivered, at, task.summary)
            if task.hasChanges { (delivered.route, delivered.checkable) = (.boardChanges(task.id), true) }
            items.append(delivered)
        } else if task.state == "done", let at = task.stateAt, let note = task.lastNote, note.by != "you" {
            // An agent's done without the fields of a delivery (an etd up to
            // 0.0.52, or a text only): its note says what.
            items.append(item("delivered:\(task.id):\(at)", .delivered, at, note.text))
        }
        if let at = task.acceptedAt {
            items.append(item("accepted:\(task.id):\(at)", .decision, at, "Accepted"))
        } else if task.state == "done", task.asks, let at = task.stateAt, let note = byOwner, !note.text.isEmpty {
            items.append(item("answered:\(task.id):\(at)", .decision, at, "Answered: " + note.text))
        } else if task.state == "dropped", let at = task.stateAt, let note = byOwner {
            items.append(item("dropped:\(task.id):\(at)", .decision, at, note.text.isEmpty ? "Dropped" : "Dropped: " + note.text))
        }
        return items
    }

    /// Failed checks on a delivered commit, beside its delivery.
    public static func failed(_ delivered: Item, checks: [String]) -> Item? {
        guard delivered.kind == .delivered, !checks.isEmpty else { return nil }
        let names = checks.count > 3 ? checks.prefix(3).joined(separator: ", ") + " and \(checks.count - 3) more" : ListFormatter.localizedString(byJoining: checks)
        return Item(id: "failed:" + delivered.id.dropFirst("delivered:".count), kind: .failedCheck, project: delivered.project,
                    at: delivered.at, title: delivered.title, detail: "Failed: " + names, route: delivered.route)
    }

    /// An agent's question in its session (the Logbook's, or a live one):
    /// open until it is answered there.
    public static func ask(machine: String, session: String, id: String, text: String, title: String, project: String,
                           at: UInt64) -> Item {
        Item(id: "ask:" + id, kind: .question, project: project, at: at, title: title, detail: line(text),
             route: .session(machine: machine, session: session))
    }

    // MARK: - Groups

    /// By project: every question, and what is newer than the project's read
    /// position (none: the last `window`; never older than `longest`). The
    /// projects with a question first, then the one with the newest news.
    public static func groups(_ items: [Item], read: [String: UInt64], now: UInt64) -> [Group] {
        var seen = Set<String>()
        var byProject: [String: [Item]] = [:]
        for item in items where seen.insert(item.id).inserted {
            let since = Self.since(read[item.project], now: now)
            guard item.kind == .question || item.at > since else { continue }
            byProject[item.project, default: []].append(item)
        }
        let groups = byProject.map { project, items -> Group in
            let questions = items.filter { $0.kind == .question }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
            let news = items.filter { $0.kind != .question }.sorted { ($0.kind, $1.at, $0.id) < ($1.kind, $0.at, $1.id) }
            let shown = Array(news.prefix(max(0, most - questions.count)))
            let hidden = news.dropFirst(shown.count)
            return Group(project: project, items: questions + shown, more: hidden.count, since: read[project],
                         hiddenUpTo: hidden.map(\.at).max())
        }
        return groups.sorted {
            let newest = { (group: Group) in group.items.map(\.at).max() ?? 0 }
            return ($0.questions > 0 ? 0 : 1, UInt64.max - newest($0), $0.project) < ($1.questions > 0 ? 0 : 1, UInt64.max - newest($1), $1.project)
        }
    }

    /// From when a project's items are new.
    static func since(_ read: UInt64?, now: UInt64) -> UInt64 {
        let floor = now > longest ? now - longest : 0
        return max(read ?? (now > window ? now - window : 0), floor)
    }

    /// The delivered items whose checks to ask for: the newest first, at
    /// most `most`.
    public static func checksToAsk(_ groups: [Group], most: Int = 8) -> [Item] {
        let items = groups.flatMap(\.items).filter { $0.kind == .delivered && $0.checkable }
        return Array(items.sorted { $0.at > $1.at }.prefix(most))
    }

    // MARK: - Read aloud

    /// A short briefing for the way to work: the questions first, then per
    /// project what failed, what was decided and what was delivered. No
    /// project is "Other work".
    public static func briefing(_ groups: [Group]) -> String {
        guard groups.contains(where: { !$0.items.isEmpty }) else { return "Nothing new since you left." }
        var parts = ["Since you left."]
        let questions = groups.flatMap { $0.items.filter { $0.kind == .question } }
        if !questions.isEmpty {
            parts.append(count(questions.count, "question waits", "questions wait") + ": " + said(questions.map(\.title)) + ".")
        }
        for group in groups where group.news > 0 {
            var sentences: [String] = []
            for (kind, word) in [(Kind.failedCheck, "Failed checks"), (.decision, "Decided"), (.delivered, "Delivered")] {
                let items = group.items.filter { $0.kind == kind }
                guard !items.isEmpty else { continue }
                sentences.append(word + ": " + said(items.map { spoken($0.title) }) + ".")
            }
            if group.more > 0 { sentences.append("And \(group.more) more.") }
            parts.append((group.project.isEmpty ? "Other work" : group.project) + ". " + sentences.joined(separator: " "))
        }
        return parts.joined(separator: " ")
    }

    /// "#12 Faster builds" is said as "12, Faster builds".
    static func spoken(_ title: String) -> String {
        guard title.hasPrefix("#"), let space = title.firstIndex(of: " ") else { return title }
        return title[title.index(after: title.startIndex)..<space] + "," + title[space...]
    }

    private static func said(_ titles: [String]) -> String {
        let titles = titles.map(spoken)
        guard titles.count > 3 else { return ListFormatter.localizedString(byJoining: titles) }
        return titles.prefix(3).joined(separator: "; ") + "; and \(titles.count - 3) more"
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        n == 1 ? "One " + one : "\(n) " + many
    }

    /// The first line, at most 160 characters.
    static func line(_ text: String) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return first.count > 160 ? String(first.prefix(159)) + "…" : first
    }
}

/// The owner's read position in each project (Board #351): here, and through
/// the Board on every device (an etd after 0.0.53). The newest counts. Times
/// are the Board's own (an item's), never this device's clock.
public struct ReadPositions: Sendable, Equatable {
    /// The most projects in one request to the Board.
    public static let most = 100

    public private(set) var positions: [String: UInt64]
    /// What the Board has; nil: not known yet, or an etd up to 0.0.53.
    private var board: [String: UInt64]?
    /// What the Board was told.
    private var told: [String: UInt64] = [:]

    public init(_ positions: [String: UInt64] = [:]) { self.positions = positions }

    public subscript(project: String) -> UInt64? { positions[project] }

    /// The Board keeps them, so the other devices have them too.
    public var shared: Bool { board != nil }

    /// Read up to `at` there; an older position changes nothing.
    public mutating func mark(_ project: String, upTo at: UInt64) {
        if positions[project].map({ $0 < at }) ?? true { positions[project] = at }
    }

    /// The Board's positions, from its overview: nil from an older etd.
    public mutating func take(_ board: [String: UInt64]?) {
        self.board = board
        for (project, at) in board ?? [:] { mark(project, upTo: at) }
    }

    /// What the Board does not have yet, the newest first if there are many.
    public func due() -> [String: UInt64] {
        guard let board else { return [:] }
        let news = positions.filter { project, at in at > max(board[project] ?? 0, told[project] ?? 0) }
        return Dictionary(uniqueKeysWithValues: news.sorted { $0.value > $1.value }.prefix(Self.most).map { ($0.key, $0.value) })
    }

    /// The Board answered.
    public mutating func sent(_ due: [String: UInt64]) { told.merge(due) { max($0, $1) } }
}
