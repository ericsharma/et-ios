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

    enum CodingKeys: String, CodingKey {
        case id, title, body, project, status, by, created, updated, refs, notes, auto, priority, branch, needs, parent, shell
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
    /// `working`, `needs-you`, `done`, `idle`; nil or empty: unknown.
    var state: String?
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

    enum CodingKeys: String, CodingKey { case name, machine, project, seen, state, doing }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        machine = try c.decode(String.self, forKey: .machine)
        project = try c.decodeIfPresent(String.self, forKey: .project)
        seen = try c.decode(UInt64.self, forKey: .seen)
        state = try c.decodeIfPresent(String.self, forKey: .state)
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

    enum CodingKeys: String, CodingKey {
        case reply, error, agents, open, unread, tasks, task, messages, wake, machine, session, with, repos
        case review, autopilot, on, machines, approvals, next, confirms, children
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
    // PLAN-autopilot §3.6
    case accept
    case revise(String)
    case auto(Bool)
    case priority(Bool)

    var json: [String: Any] {
        switch self {
        case .done(let note): ["do": "done", "note": note]
        case .drop(let note): ["do": "drop", "note": note]
        case .reopen: ["do": "reopen"]
        case .give(let to): ["do": "give", "to": to]
        case .note(let text): ["do": "note", "text": text]
        case .accept: ["do": "accept"]
        case .revise(let text): ["do": "revise", "text": text]
        case .auto(let on): ["do": "auto", "on": on]
        case .priority(let on): ["do": "priority", "on": on]
        }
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
