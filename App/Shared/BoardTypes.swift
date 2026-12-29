import Foundation

/// The Board's JSON (etd `crates/et-proto/src/board.rs`, PLAN-board §6).
/// Every field the app does not need is left out, and every optional field
/// is optional here, so etd can add fields with no app change. A wrong name
/// gives nil and no error: ETCore's AppTypesTests read etd's own examples with
/// these types, so this file imports only Foundation.

/// `you`, `anyone`, or an agent `<machine>/<session>`.
typealias BoardWho = String

struct BoardStatus: Decodable, Hashable, Sendable {
    /// `open`, `starting`, `waiting`, `doing`, `review`, `blocked`, `done`, `dropped`.
    var state: String
    var by: BoardWho?
    var since: UInt64?
    var why: String?
    var at: UInt64?
    /// review: what the agent delivered (PLAN-autopilot §3.6).
    var delivery: String?
    /// review: its branch's commit then; nil: no branch, or an older etd (docs/PLAN-review.md §3.1).
    var tip: String?
    /// waiting: the machine that is off; the agent starts when it is back (Board #122).
    var machine: String?

    var closed: Bool { state == "done" || state == "dropped" }
    /// An agent has it, or one is starting on it (etd 0.0.29).
    var held: Bool { state == "doing" || state == "starting" }
    /// `starts when <machine> is back`; nil in any other state.
    var waits: String? { state == "waiting" ? "starts when \(machine ?? "its machine") is back" : nil }
}

struct BoardNote: Decodable, Hashable, Sendable {
    var by: BoardWho
    var at: UInt64
    var text: String
    /// From a shell on this machine, not confirmed in the app (Board #236).
    var shell: String? = nil

    var saidBy: String { boardSaidBy(by, shell: shell) }
}

/// Who wrote a note or message, or added a task, in words (etd `said_by`, Board #236). By
/// `you` from a shell, it is no approval: an agent can do that too.
func boardSaidBy(_ who: BoardWho, shell: String?) -> String {
    guard let shell, !shell.isEmpty else { return who }
    return "a shell on \(shell), not confirmed"
}

/// Who started a child agent (Board #119, etd `et-proto/src/children.rs`).
struct BoardParent: Decodable, Hashable, Sendable {
    /// The agent that gets the child's answer.
    var by: BoardWho
    /// The task that agent was doing: the child stands below it.
    var task: UInt32?
    /// That agent's session ended first: the child is the owner's.
    var ended: Bool?
}

/// A child agent on its parent's task page: the status in one word.
struct BoardChild: Decodable, Identifiable, Hashable, Sendable {
    var id: UInt32
    var title: String
    var state: String
}

struct BoardTask: Decodable, Identifiable, Hashable, Sendable {
    var id: UInt32
    var title: String
    var body: String?
    var project: String?
    var forWho: BoardWho
    var status: BoardStatus
    var by: BoardWho
    var created: UInt64
    var updated: UInt64
    var refs: [String]?
    var notes: [BoardNote]?
    /// PLAN-autopilot: may run on its own; goes first; worktree branch; required abilities.
    var auto: Bool?
    var priority: Bool?
    var branch: String?
    var needs: [String]? = nil
    /// Set on a child agent's task.
    var parent: BoardParent? = nil
    /// As `BoardNote.shell`: a shell added it (Board #300).
    var shell: String? = nil
    /// The branch's commit when the owner last revised it (docs/PLAN-review.md §3.1).
    var reviewed: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, body, project, status, by, created, updated, refs, notes, auto, priority, branch, needs, parent, shell, reviewed
        case forWho = "for"
    }

    var saidBy: String { boardSaidBy(by, shell: shell) }

    var parentTask: UInt32? { parent?.task }
    /// A child whose parent is still there: its answer is the parent's.
    var parentWaits: Bool { parent.map { $0.ended != true } ?? false }

    /// The agent to answer: the one doing it, else the one it is for, else
    /// the agent that made it. Nil: only you and "anyone".
    var agent: BoardWho? {
        [status.by, forWho, by].compactMap { $0 }.first { $0.contains("/") }
    }
}

struct BoardMessage: Decodable, Identifiable, Hashable, Sendable {
    var id: UInt32
    var from: BoardWho
    var to: BoardWho
    var task: UInt32?
    var text: String
    var at: UInt64
    var read: UInt64?
    /// As `BoardNote.shell`.
    var shell: String? = nil

    var saidBy: String { boardSaidBy(from, shell: shell) }
}

struct BoardAgent: Decodable, Identifiable, Hashable, Sendable {
    /// `<machine>/<session>`.
    var name: String
    var machine: String
    var project: String?
    var seen: UInt64
    /// `working`, `needs-you`, `done`, `idle`, `failed`; nil or empty: unknown.
    var state: String?
    /// What it asks in `needs-you`, the error in `failed`; nil: not known
    /// (an etd before 0.0.52, or a session that is not recorded).
    var about: String?
    /// The tasks it is doing.
    var doing: [Doing]

    var id: String { name }
    /// The manymux session: the part after the machine.
    var session: String { String(name.split(separator: "/", maxSplits: 1).last ?? "") }

    /// `[id, title]` in JSON (a Rust tuple).
    struct Doing: Decodable, Hashable, Sendable {
        var id: UInt32
        var title: String

        init(from decoder: Decoder) throws {
            var pair = try decoder.unkeyedContainer()
            id = try pair.decode(UInt32.self)
            title = try pair.decode(String.self)
        }
    }

    enum CodingKeys: String, CodingKey { case name, machine, project, seen, state, about, doing }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        machine = try c.decode(String.self, forKey: .machine)
        project = try c.decodeIfPresent(String.self, forKey: .project)
        seen = try c.decode(UInt64.self, forKey: .seen)
        state = try c.decodeIfPresent(String.self, forKey: .state)
        about = try c.decodeIfPresent(String.self, forKey: .about)
        doing = try c.decodeIfPresent([Doing].self, forKey: .doing) ?? []
    }
}

/// One login's usage window (PLAN-agents): percent used, reset time.
struct BoardUsage: Decodable, Hashable, Sendable {
    var used: Double
    var resets: UInt64?
}

/// A machine as Autopilot sees it (PLAN-autopilot §3.1, Board #118).
struct AutopilotMachine: Decodable, Hashable, Sendable, Identifiable {
    var machine: String
    var slots: Int
    var running: [UInt32]
    var fiveHour: BoardUsage?
    var weekly: BoardUsage?
    var pausedUntil: UInt64?
    var why: String?
    /// One-line summary of what this machine can do (`etd machines`).
    var abilitiesText: String? = nil

    var id: String { machine }

    enum CodingKeys: String, CodingKey {
        case machine, slots, running, weekly, why
        case fiveHour = "five_hour"
        case pausedUntil = "paused_until"
        case abilitiesText = "abilities_text"
    }
}

/// A standing approval (PLAN-autopilot §3.2).
struct AutopilotApproval: Decodable, Hashable, Sendable, Identifiable {
    var id: UInt32
    var project: String
    var forWho: BoardWho?
    var perDay: Int
    var until: UInt64?
    var usedToday: Int?

    enum CodingKeys: String, CodingKey {
        case id, project, until
        case forWho = "for"
        case perDay = "per_day"
        case usedToday = "used_today"
    }
}

/// The overview's short Autopilot line.
struct AutopilotSummary: Decodable, Hashable, Sendable {
    var on: Bool
    var running: Int?
    var free: Int?
}

/// An owner-only change a shell asked for, waiting for Confirm or Deny in
/// the app (PLAN-autopilot §4.1, etd 079d3cd). Expires after 10 minutes.
struct BoardConfirm: Decodable, Hashable, Sendable, Identifiable {
    var id: UInt32
    /// "start #12 on trigkey (from a shell on mac-mini)": one line; a long
    /// text in it is cut to 80 characters and "(+N more chars)".
    var what: String
    /// The whole text of a message, revision, reason or note, with its
    /// lines, when `what` cuts it (etd 40441d7, Board #237). Absent: `what`
    /// has all of it.
    var text: String? = nil
    /// Seconds since 1970.
    var asked: UInt64

    /// Confirm or Deny it, with the words shown here.
    func answer(yes: Bool) -> BoardOp { .confirm(id, yes: yes, what: what, text: text ?? "") }

    /// A confirm push's `what`: its body is `Confirm: <what>?`.
    static func what(push body: String) -> String? {
        guard body.hasPrefix("Confirm: "), body.hasSuffix("?") else { return nil }
        return String(body.dropFirst(9).dropLast())
    }
}

/// A repository that two or more machines have (etd `et-proto/src/repos.rs`,
/// etd 0.0.40): how far each checkout is from origin.
struct BoardRepo: Decodable, Identifiable, Hashable, Sendable {
    var name: String
    /// `github.com/ericsharma/etd`.
    var origin: String
    var checkouts: [BoardCheckout]

    var id: String { origin }
}

struct BoardCheckout: Decodable, Identifiable, Hashable, Sendable {
    var machine: String
    /// The folder in the machine's home folder.
    var name: String
    /// `level`, `behind`, `blind` (it cannot ask origin), `off_origin`,
    /// `changed`, `unpushed`, `split`.
    var state: String
    /// The state in words: "split: 1 commit here, 2 on origin".
    var text: String
    /// Why git did not move it forward, or why it is blind.
    var why: String?
    /// When the machine last looked.
    var seen: UInt64
    /// Since when it is not level; 0: it is.
    var since: UInt64
    /// The agents at work in it: they bring it level themselves.
    var agents: [BoardWho]?
    /// The open task that brings it level.
    var task: UInt32?
    /// `BoardOp.reposFix` can start an agent for it.
    var fix: Bool

    var id: String { "\(machine)/\(name)" }
    var level: Bool { state == "level" }
    var blind: Bool { state == "blind" }
}

/// A task's branch as etd's op `changes` shows it (docs/PLAN-review.md §3.3):
/// its commits, files, diff, and the checks etd recorded on its commits.
struct BoardChanges: Decodable, Hashable, Sendable {
    var id: UInt32
    var machine: String
    var project: String
    var branch: String
    /// Origin's main branch there.
    var main: String
    /// Where the branch leaves main.
    var fork: String
    /// Where the diff starts: the `since` asked for, or `fork`.
    var from: String
    /// The branch now.
    var tip: String
    /// The branch when it was delivered; empty: not known.
    var delivered: String
    /// The branch when the owner last revised it; empty: never.
    var reviewed: String
    /// Why the diff starts at `fork` and not at the `since` asked for.
    var sinceWhy: String
    /// `from..tip`, newest first.
    var commits: [Commit]
    /// Every file of the diff, also after a cut.
    var files: [File]
    var diff: String
    /// The diff stops before its end, at the start of a file.
    var cut: Bool
    /// The checks of every commit from `fork` to `tip`.
    var checks: [CheckRun]
    /// The names of the checks that main's commits had lately.
    var usual: [String]

    struct Commit: Decodable, Hashable, Sendable, Identifiable {
        var id: String
        var at: UInt64
        var subject: String
    }

    struct File: Decodable, Hashable, Sendable, Identifiable {
        var path: String
        /// The name before a rename.
        var from: String?
        /// Nil for a binary file.
        var added: Int?
        var removed: Int?

        var id: String { path }
    }

    /// One `etd check` run: on the commit whose tree it ran on (§2.1).
    struct CheckRun: Decodable, Hashable, Sendable {
        var commit: String
        var name: String
        /// The exit code; 128 + the signal when it was killed.
        var code: Int
        var at: UInt64
        var secs: Double?
        var by: String?
        /// The last lines it printed.
        var tail: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, machine, project, branch, main, fork, from, tip, delivered, reviewed, commits, files, diff, cut, checks, usual
        case sinceWhy = "since_why"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        id = try c.decode(UInt32.self, forKey: .id)
        machine = try text(.machine)
        project = try text(.project)
        branch = try text(.branch)
        main = try text(.main)
        fork = try text(.fork)
        tip = try c.decode(String.self, forKey: .tip)
        from = try c.decodeIfPresent(String.self, forKey: .from) ?? fork
        delivered = try text(.delivered)
        reviewed = try text(.reviewed)
        sinceWhy = try text(.sinceWhy)
        commits = try c.decodeIfPresent([Commit].self, forKey: .commits) ?? []
        files = try c.decodeIfPresent([File].self, forKey: .files) ?? []
        diff = try text(.diff)
        cut = try c.decodeIfPresent(Bool.self, forKey: .cut) ?? false
        checks = try c.decodeIfPresent([CheckRun].self, forKey: .checks) ?? []
        usual = try c.decodeIfPresent([String].self, forKey: .usual) ?? []
    }

    /// The branch is not at the commit that was delivered.
    var moved: Bool { !delivered.isEmpty && delivered != tip }

    var added: Int { files.reduce(0) { $0 + ($1.added ?? 0) } }
    var removed: Int { files.reduce(0) { $0 + ($1.removed ?? 0) } }

    /// "3 files · +40 −2".
    var sizeLine: String {
        "\(files.count) file\(files.count == 1 ? "" : "s") · +\(added) −\(removed)"
    }

    /// A check by name, on the tip (§4): what main usually has, then the
    /// others the branch had.
    struct Check: Hashable, Identifiable {
        enum State { case passed, failed, unknown }

        var name: String
        /// Its last run on the tip.
        var run: CheckRun?
        /// With no run on the tip: its last run on an older commit of the branch.
        var older: CheckRun?

        var id: String { name }
        var state: State { run.map { $0.code == 0 ? .passed : .failed } ?? .unknown }
    }

    var checkRows: [Check] {
        var names = usual
        for run in checks where !names.contains(run.name) { names.append(run.name) }
        let last = { (runs: [CheckRun]) in runs.max { $0.at < $1.at } }
        return names.map { name in
            let runs = checks.filter { $0.name == name }
            let run = last(runs.filter { $0.commit == tip })
            return Check(name: name, run: run, older: run == nil ? last(runs) : nil)
        }
    }

    /// "2 passed · 1 unknown"; "No checks recorded" when there are none.
    var checksLine: String {
        let rows = checkRows
        guard !rows.isEmpty else { return "No checks recorded" }
        let counts: [(Check.State, String)] = [(.failed, "failed"), (.passed, "passed"), (.unknown, "unknown")]
        return counts.compactMap { state, word in
            let n = rows.filter { $0.state == state }.count
            return n == 0 ? nil : "\(n) \(word)"
        }.joined(separator: " · ")
    }
}

/// The first 7 characters of a commit's hash.
func shortHash(_ hash: String) -> String { String(hash.prefix(7)) }

/// `board::Reply`: one flat struct; `reply` says which fields are set.
struct BoardReply: Decodable, Sendable {
    var reply: String
    var error: String?
    // overview
    var forYou: [BoardTask]?
    var review: [BoardTask]?
    /// Owner only; absent when nothing waits.
    var confirms: [BoardConfirm]?
    // overview (summary); autopilot (`on`, machines, approvals, next)
    var autopilot: AutopilotSummary?
    var on: Bool?
    var machines: [AutopilotMachine]?
    var approvals: [AutopilotApproval]?
    var next: UInt32?
    var nextWhy: String? = nil
    var agents: [BoardAgent]?
    var open: Int?
    var unread: Int?
    /// When the owner last had each session on a screen (Unix seconds); nil:
    /// etd is older than 0.0.52.
    var opened: [String: UInt64]? = nil
    // tasks
    var tasks: [BoardTask]?
    // task, changed
    var task: BoardTask?
    // task: the child agents it started (Board #119)
    var children: [BoardChild]? = nil
    // task, inbox
    var messages: [BoardMessage]?
    /// told: what waking did (empty: nothing to do).
    var wake: String?
    // started
    var machine: String?
    var session: String?
    /// The tasks the same agent does after `id` (Board #220); an older etd
    /// leaves it out and starts only `id`.
    var with: [UInt32]?
    // repos
    var repos: [BoardRepo]?
    // changes
    var changes: BoardChanges? = nil

    enum CodingKeys: String, CodingKey {
        case reply, error, agents, open, unread, tasks, task, messages, wake, machine, session, with, repos, changes
        case review, autopilot, on, machines, approvals, next, confirms, children, opened
        case nextWhy = "next_why"
        case forYou = "for_you"
    }
}

struct BoardError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// The ops the app sends (`board::Op`); the device is always `you`.
enum BoardOp: Sendable {
    case overview
    case list(all: Bool)
    case show(UInt32)
    case add(title: String, body: String, forWho: BoardWho)
    case change(UInt32, BoardChange)
    /// `wake`: if the agent is done or idle, etd types a line into its
    /// session so it reads the message now (T4).
    case tell(to: BoardWho, task: UInt32?, text: String, wake: Bool)
    /// A new agent on machine `on` works on task `id`, in manymux session
    /// `task-<id>` (T4), then on the tasks of `with` in that order (Board #220).
    case start(UInt32, on: String, with: [UInt32])
    case inbox(peek: Bool)
    // PLAN-autopilot §4.1 (owner only)
    case autopilot
    case autopilotSet(on: Bool)
    case allow(project: String, forWho: BoardWho?, perDay: Int, until: UInt64?)
    case revoke(UInt32)
    /// Confirm (`yes`) or Deny a change a shell asked for (`BoardConfirm`).
    /// Confirm answers with the change's own reply; Deny answers `ok`.
    /// `what` and `text`: the words the app showed, exactly as they came;
    /// the Board refuses an answer to other words than its own, which a
    /// machine between could show (etd Board #297). Nil: not shown.
    case confirm(UInt32, yes: Bool, what: String?, text: String?)
    /// The repositories on two or more machines (etd 0.0.40).
    case repos
    /// A new agent on `machine` brings its checkout `~/<repo>` level with
    /// origin; answers `started`.
    case reposFix(repo: String, machine: String)
    /// A task's branch from `since` (nil: from main), with its checks;
    /// answers `changes` (docs/PLAN-review.md §3.3).
    case changes(UInt32, since: String?)
    /// When this device last had these sessions on the screen; at most
    /// `OpenedTimes.most` (etd Board #416).
    case opened([String: UInt64])

    var json: String {
        let op: [String: Any]
        switch self {
        case .overview: op = ["op": "overview"]
        case .list(let all): op = ["op": "list", "all": all]
        case .show(let id): op = ["op": "show", "id": id]
        case .add(let title, let body, let forWho):
            op = ["op": "add", "task": ["title": title, "body": body, "for": forWho]]
        case .change(let id, let change): op = ["op": "change", "id": id, "change": change.json]
        case .tell(let to, let task, let text, let wake):
            var tell: [String: Any] = ["op": "tell", "to": to, "text": text, "wake": wake]
            if let task { tell["task"] = task }
            op = tell
        case .start(let id, let on, let with):
            var start: [String: Any] = ["op": "start", "id": id, "on": on]
            if !with.isEmpty { start["with"] = with }
            op = start
        case .inbox(let peek): op = ["op": "inbox", "peek": peek]
        case .autopilot: op = ["op": "autopilot"]
        case .autopilotSet(let on): op = ["op": "autopilot_set", "on": on]
        case .allow(let project, let forWho, let perDay, let until):
            var allow: [String: Any] = ["op": "allow", "project": project, "per_day": perDay]
            if let forWho { allow["for"] = forWho }
            if let until { allow["until"] = until }
            op = allow
        case .revoke(let id): op = ["op": "revoke", "id": id]
        case .confirm(let id, let yes, let what, let text):
            var confirm: [String: Any] = ["op": "confirm", "id": id, "yes": yes]
            if let what { confirm["what"] = what }
            if let text { confirm["text"] = text }
            op = confirm
        case .repos: op = ["op": "repos"]
        case .reposFix(let repo, let machine): op = ["op": "repos_fix", "repo": repo, "machine": machine]
        case .changes(let id, let since): op = ["op": "changes", "id": id, "since": since ?? ""]
        case .opened(let sessions): op = ["op": "opened", "sessions": sessions]
        }
        let ask: [String: Any] = ["by": ["kind": "you"], "op": op]
        let data = (try? JSONSerialization.data(withJSONObject: ask)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// `board::Change` (the owner does not claim or block).
enum BoardChange: Sendable {
    case done(note: String)
    case drop(note: String)
    case reopen
    case give(to: BoardWho)
    case note(String)
    // PLAN-autopilot §3.6. `tip`: the branch's commit the owner looked at;
    // Accept merges nothing when the branch is elsewhere (docs/PLAN-review.md §3.2).
    case accept(tip: String?)
    case revise(String, tip: String?)
    case auto(Bool)
    case priority(Bool)

    var json: [String: Any] {
        switch self {
        case .done(let note): ["do": "done", "note": note]
        case .drop(let note): ["do": "drop", "note": note]
        case .reopen: ["do": "reopen"]
        case .give(let to): ["do": "give", "to": to]
        case .note(let text): ["do": "note", "text": text]
        case .accept(let tip): Self.with(tip, ["do": "accept"])
        case .revise(let text, let tip): Self.with(tip, ["do": "revise", "text": text])
        case .auto(let on): ["do": "auto", "on": on]
        case .priority(let on): ["do": "priority", "on": on]
        }
    }

    private static func with(_ tip: String?, _ change: [String: Any]) -> [String: Any] {
        guard let tip, !tip.isEmpty else { return change }
        return change.merging(["tip": tip]) { $1 }
    }
}

/// "5m ago" for a Board time (seconds since 1970).
func boardAgo(_ at: UInt64) -> String {
    let seconds = max(0, Int(Date().timeIntervalSince1970) - Int(at))
    switch seconds {
    case ..<60: return "now"
    case ..<3600: return "\(seconds / 60)m ago"
    case ..<86400: return "\(seconds / 3600)h ago"
    default: return "\(seconds / 86400)d ago"
    }
}

/// "#3, #4 and #5".
func idsText(_ ids: [UInt32]) -> String {
    let ids = ids.map { "#\($0)" }
    guard let last = ids.last, ids.count > 1 else { return ids.joined() }
    return ids.dropLast().joined(separator: ", ") + " and " + last
}
