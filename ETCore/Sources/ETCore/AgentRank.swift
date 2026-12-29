import Foundation

/// Where a session stands on Home, the most urgent first (docs/PLAN-focus.md
/// §3.1).
public enum AgentGroup: Int, CaseIterable, Comparable, Sendable {
    /// It waits for an answer, or an error stopped it.
    case asks
    case working
    /// It finished, and this device has not opened it since.
    case done
    /// Opened since its last words.
    case read
    /// A shell, or an agent with no activity for a day.
    case quiet

    public static func < (a: AgentGroup, b: AgentGroup) -> Bool { a.rawValue < b.rawValue }
}

/// What is known of one session.
public struct AgentFacts: Equatable, Sendable {
    /// "machine/session".
    public var id: String
    /// An AI agent runs in it (not a shell or another program).
    public var isAgent: Bool
    public var working: Bool
    /// When it began to wait at a permission prompt.
    public var asked: Date?
    /// When an error ended its turn.
    public var failed: Date?
    /// Its last reply ends with a question that nobody answered.
    public var question: Bool
    /// Its last words; for a session with no transcript, its last output.
    public var active: Date
    /// When this device last had it on the screen.
    public var opened: Date?
    public var bell: Bool

    public init(id: String, isAgent: Bool, working: Bool = false, asked: Date? = nil, failed: Date? = nil, question: Bool = false,
                active: Date, opened: Date? = nil, bell: Bool = false) {
        self.id = id
        self.isAgent = isAgent
        self.working = working
        self.asked = asked
        self.failed = failed
        self.question = question
        self.active = active
        self.opened = opened
        self.bell = bell
    }
}

/// The one ranking of sessions: Home, the swipe, the iPad's tabs and ⌘1–9
/// use it.
public struct AgentRank: Sendable {
    /// An agent with no activity for this long is quiet.
    public static let quietAfter: TimeInterval = 24 * 3600
    /// The last words reach the archive a few seconds late, and two machines'
    /// clocks differ a little.
    public static let grace: TimeInterval = 5

    /// When each working session was first seen at work. It is sorted by
    /// this: an agent at work writes all the time, and its row must not jump.
    private var since: [String: Date] = [:]

    public init() {}

    public static func group(_ facts: AgentFacts, now: Date) -> AgentGroup {
        guard facts.isAgent else {
            // A bell in a shell: a long command finished.
            return facts.bell ? .done : .quiet
        }
        // Words after the prompt: it was answered at the machine.
        if let asked = facts.asked, facts.active <= asked.addingTimeInterval(grace) { return .asks }
        // The owner has seen the error once it was opened; words after it: it
        // went on.
        if let failed = facts.failed, !facts.working, facts.active <= failed.addingTimeInterval(grace),
           now.timeIntervalSince(failed) <= quietAfter, facts.opened.map({ $0 < failed }) ?? true { return .asks }
        // A day old: the owner left it, so it is quiet like the others.
        if facts.question, now.timeIntervalSince(facts.active) <= quietAfter { return .asks }
        if facts.working { return .working }
        if facts.bell { return .done }
        if now.timeIntervalSince(facts.active) > quietAfter { return .quiet }
        if let opened = facts.opened, facts.active <= opened.addingTimeInterval(grace) { return .read }
        return .done
    }

    /// Every session with its group, in order: by group, the newest first.
    public mutating func order(_ all: [AgentFacts], now: Date) -> [(id: String, group: AgentGroup)] {
        let ranked = all.map { ($0, Self.group($0, now: now)) }
        var working: [String: Date] = [:]
        for (facts, group) in ranked where group == .working {
            working[facts.id] = since[facts.id] ?? facts.active
        }
        since = working
        func time(_ facts: AgentFacts) -> Date { working[facts.id] ?? facts.active }
        return ranked.sorted { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            let (ta, tb) = (time(a.0), time(b.0))
            return ta != tb ? ta > tb : a.0.id < b.0.id
        }.map { ($0.0.id, $0.1) }
    }

    /// The swipe's order after a session is opened: that one, then the rest
    /// as ranked. So the first swipe goes to the most urgent other one.
    public static func ring(_ ranked: [String], opened: String) -> [String] {
        [opened] + ranked.filter { $0 != opened }
    }

    /// `id` wants attention while the owner is in `current`: it goes directly
    /// after it, behind the ones that waited before (`waiting`). The others
    /// keep their order.
    public static func callNext(_ id: String, in ring: [String], current: String, waiting: Set<String>) -> [String] {
        guard id != current else { return ring }
        var out = ring.filter { $0 != id }
        guard let here = out.firstIndex(of: current) else { return ring }
        var at = here + 1
        while at < out.count, waiting.contains(out[at]) { at += 1 }
        out.insert(id, at: at)
        return out
    }

    /// What a session is called: its Board task, else what its terminal says,
    /// else the Logbook's headline, else its name. A title that names only
    /// the program ("Claude Code") says nothing.
    public static func title(task: String?, terminal: String, headline: String?, name: String, program: String?) -> String {
        let terminal = Manymux.cleanTitle(terminal).trimmingCharacters(in: .whitespaces)
        let empty = [name, program ?? name].map { $0.lowercased() }
        if let task, !task.isEmpty { return task }
        if !terminal.isEmpty, !empty.contains(terminal.lowercased()) { return terminal }
        if let headline, !headline.isEmpty { return headline }
        return name
    }

    /// The project a session works in: the repository's name, else the
    /// folder; nil in a home folder.
    public static func project(repo: String?, cwd: String) -> String? {
        if let repo, !repo.isEmpty {
            var name = repo.split(whereSeparator: { $0 == "/" || $0 == ":" }).last.map(String.init) ?? repo
            if name.hasSuffix(".git") { name.removeLast(4) }
            return name.isEmpty ? nil : name
        }
        let parts = cwd.split(separator: "/")
        if parts.isEmpty || parts == ["root"] { return nil }
        if parts.count == 2, ["home", "Users"].contains(parts[0]) { return nil }
        return parts.last.map(String.init)
    }
}
