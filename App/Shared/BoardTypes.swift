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

/// One of several questions on a task (etd `board::Question`, Board #455).
struct BoardAsk: Decodable, Hashable, Sendable {
    var text: String
    var choices: [String]

    init(text: String, choices: [String]) {
        self.text = text
        self.choices = choices
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        choices = try c.decodeIfPresent([String].self, forKey: .choices) ?? []
    }

    enum CodingKeys: String, CodingKey { case text, choices }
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
    /// What the agent said of its last delivery, in fields; kept when the
    /// task closes. Nil: none, or an etd up to 0.0.52 (Board #405).
    var delivery: BoardDelivery? = nil
    /// The owner's Accept. A `done` is none, whoever sent it.
    var accepted: BoardAccepted? = nil
    /// Tasks that must be done first (plans/005); nil: none.
    var after: [UInt32]? = nil
    /// Set when Autopilot started it, or on a child agent's task.
    var budget: BoardBudget? = nil
    /// An agent's question to you: the answers to tap (Board #447). Nil: none,
    /// or an older etd, which has them as lines of `body` only.
    var choices: [String]? = nil
    /// Several questions at once, each with its choices (Board #455). Nil:
    /// none, or an older etd, which has them as lines of `body` only.
    var questions: [BoardAsk]? = nil
    /// While it is blocked: when etd opens it again (Unix seconds, UTC;
    /// Board #450). Nil: never, or an etd up to 0.0.52.
    var later: UInt64? = nil
    /// When it came back from `later`, until its next change.
    var back: UInt64? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, body, project, status, by, created, updated, refs, notes, auto, priority, branch, needs, parent, shell, reviewed
        case delivery, accepted, after, budget, choices, later, back, questions
        case forWho = "for"
    }

    /// When it comes back, while it waits for a date (Board #450).
    var waitsUntil: UInt64? {
        guard status.state == "blocked", let later, later > 0 else { return nil }
        return later
    }

    /// The task has work that `changes` can show: its branch, or the commit
    /// its delivery names (also after the task closed, or on main).
    var hasChanges: Bool { !(branch ?? "").isEmpty || !(delivery?.source ?? "").isEmpty }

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

/// An Autopilot task's budget (etd's `Budget`). A limit of 0 is none: a
/// child agent's (Board #119).
struct BoardBudget: Decodable, Hashable, Sendable {
    var calls: Int
    var limitCalls: Int
    var limitSecs: Int
    /// When the agent started (again, after a revision).
    var started: UInt64
    var claudeSession: String?
    /// The model its agent starts with (etd Board #460); nil: the machine's default.
    var model: String? = nil

    enum CodingKeys: String, CodingKey {
        case calls, started, model
        case limitCalls = "limit_calls"
        case limitSecs = "limit_secs"
        case claudeSession = "claude_session"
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
    /// Where Autopilot starts nothing there, in percent of each window
    /// (etd Board #460). Nil: an etd up to 0.0.52, with 80 and 70 everywhere.
    var fiveHourCeiling: Int? = nil
    var weeklyCeiling: Int? = nil

    var id: String { machine }

    enum CodingKeys: String, CodingKey {
        case machine, slots, running, weekly, why
        case fiveHour = "five_hour"
        case pausedUntil = "paused_until"
        case abilitiesText = "abilities_text"
        case fiveHourCeiling = "five_hour_ceiling"
        case weeklyCeiling = "weekly_ceiling"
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
    /// The machines its tasks may run on; nil: any.
    var on: [String]? = nil

    enum CodingKeys: String, CodingKey {
        case id, project, until, on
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

/// What an agent says of its work with `deliver` or `done` (etd
/// `evidence::Delivery`, Board #405): its word, never a result. Every field
/// may be absent; the task's text has all of it for an older app.
struct BoardDelivery: Decodable, Hashable, Sendable {
    /// A submodule's or another revision it builds on.
    struct Revision: Decodable, Hashable, Sendable {
        var name: String
        var revision: String

        init(name: String, revision: String) {
            self.name = name
            self.revision = revision
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            revision = try c.decodeIfPresent(String.self, forKey: .revision) ?? ""
        }

        enum CodingKeys: String, CodingKey { case name, revision }
    }

    /// A check it says ran, or a thing it skipped, and its words of it.
    struct Said: Decodable, Hashable, Sendable {
        var name: String
        var text: String

        init(name: String, text: String) {
            self.name = name
            self.text = text
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        }

        enum CodingKeys: String, CodingKey { case name, text }

        /// "macos-check: passed on mac-mini".
        var line: String { text.isEmpty ? name : "\(name): \(text)" }
    }

    /// Who delivered it, when, and the machine whose checkout has `source`:
    /// the Board sets them.
    var by: String
    var at: UInt64
    var machine: String
    /// The commit delivered; empty: none named.
    var source: String
    /// The commit before the work's first.
    var base: String
    var depends: [Revision]
    var summary: String
    var ran: [Said]
    var skipped: [Said]
    var compatibility: String
    var risks: [String]
    /// What to look at first.
    var focus: [String]
    /// Pictures of the work (etd Board #449); the Board's op `shot` has
    /// their bytes. Empty from an etd up to 0.0.52.
    var shots: [BoardShot]

    enum CodingKeys: String, CodingKey {
        case by, at, machine, source, base, depends, summary, ran, skipped, compatibility, risks, focus, shots
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        by = try text(.by)
        at = try c.decodeIfPresent(UInt64.self, forKey: .at) ?? 0
        machine = try text(.machine)
        source = try text(.source)
        base = try text(.base)
        depends = try c.decodeIfPresent([Revision].self, forKey: .depends) ?? []
        summary = try text(.summary)
        ran = try c.decodeIfPresent([Said].self, forKey: .ran) ?? []
        skipped = try c.decodeIfPresent([Said].self, forKey: .skipped) ?? []
        compatibility = try text(.compatibility)
        risks = try c.decodeIfPresent([String].self, forKey: .risks) ?? []
        focus = try c.decodeIfPresent([String].self, forKey: .focus) ?? []
        shots = try c.decodeIfPresent([BoardShot].self, forKey: .shots) ?? []
    }
}

/// A picture of a delivery (etd `evidence::Shot`, Board #449): kept on the
/// Board's machine by its hash.
struct BoardShot: Decodable, Hashable, Sendable, Identifiable {
    /// The file's name as the agent made it.
    var name: String
    /// The agent's words: the device, light or dark.
    var caption: String
    /// The commit checked out when it was made; empty: not known.
    var commit: String
    var at: UInt64
    /// `png` or `jpeg`.
    var kind: String
    /// SHA-256 of the bytes: what op `shot` asks for, and the cache's name.
    var hash: String
    var bytes: UInt64
    /// In pixels; 0: not known.
    var width: Int
    var height: Int

    var id: String { hash }

    enum CodingKeys: String, CodingKey { case name, caption, commit, at, kind, hash, bytes, width, height }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        name = try text(.name)
        caption = try text(.caption)
        commit = try text(.commit)
        at = try c.decodeIfPresent(UInt64.self, forKey: .at) ?? 0
        kind = try text(.kind)
        hash = try text(.hash)
        bytes = try c.decodeIfPresent(UInt64.self, forKey: .bytes) ?? 0
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
    }
}

/// The owner's Accept of a delivery (etd `evidence::Accepted`).
struct BoardAccepted: Decodable, Hashable, Sendable {
    var at: UInt64
    /// The commit accepted; empty: not known (an older app, a text delivery).
    var tip: String

    init(at: UInt64, tip: String) {
        self.at = at
        self.tip = tip
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decodeIfPresent(UInt64.self, forKey: .at) ?? 0
        tip = try c.decodeIfPresent(String.self, forKey: .tip) ?? ""
    }

    enum CodingKeys: String, CodingKey { case at, tip }
}

/// What a running session's folder has changed so far (etd's
/// `review::FolderChanges`, Board #448), from that session's machine: not
/// committed yet, or since the session began. Its files and commits are
/// those of `changes`.
struct FolderChanges: Decodable, Hashable, Sendable {
    var folder: String
    /// Not empty: nothing more is said (not a repository, Do not record).
    var why: String
    var top: String
    var branch: String
    var head: String
    /// When the session began; 0: not known.
    var began: UInt64
    var sinceStart: Bool
    var from: String
    var commits: [BoardChanges.Commit]
    var files: [BoardChanges.File]
    var diff: String
    var cut: Bool
    /// Files in each scope, whichever was asked: the count on the button.
    var uncommitted: Int
    var sinceBegan: Int
    /// Other sessions of that machine in the same checkout.
    var others: [String]

    enum CodingKeys: String, CodingKey {
        case folder, why, top, branch, head, began, from, commits, files, diff, cut, uncommitted, others
        case sinceStart = "since_start"
        case sinceBegan = "since_began"
    }

    /// Every field is optional: an etd that leaves one out says none.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        func count(_ key: CodingKeys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: key) ?? 0 }
        folder = try text(.folder)
        why = try text(.why)
        top = try text(.top)
        branch = try text(.branch)
        head = try text(.head)
        began = try c.decodeIfPresent(UInt64.self, forKey: .began) ?? 0
        sinceStart = try c.decodeIfPresent(Bool.self, forKey: .sinceStart) ?? false
        from = try text(.from)
        commits = try c.decodeIfPresent([BoardChanges.Commit].self, forKey: .commits) ?? []
        files = try c.decodeIfPresent([BoardChanges.File].self, forKey: .files) ?? []
        diff = try text(.diff)
        cut = try c.decodeIfPresent(Bool.self, forKey: .cut) ?? false
        uncommitted = try count(.uncommitted)
        sinceBegan = try count(.sinceBegan)
        others = try c.decodeIfPresent([String].self, forKey: .others) ?? []
    }

    var added: Int { files.reduce(0) { $0 + ($1.added ?? 0) } }
    var removed: Int { files.reduce(0) { $0 + ($1.removed ?? 0) } }

    /// "3 files · +40 −2".
    var sizeLine: String {
        "\(files.count) file\(files.count == 1 ? "" : "s") · +\(added) −\(removed)"
    }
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
    /// How each check stands on `tip`, as etd finds it (Board #405); empty
    /// from an older etd.
    var results: [CheckResult]
    /// What the agent says, beside what etd finds.
    var delivery: BoardDelivery?
    /// Nil: the Board's etd is older; `checkRows` as before.
    var stages: Stages?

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
        /// The command it ran; nil from an older etd.
        var cmd: String? = nil
    }

    /// One check on `tip` (etd `evidence::CheckResult`): its class, how it
    /// stands, and the agent's word of it apart.
    struct CheckResult: Decodable, Hashable, Sendable, Identifiable {
        enum Kind: String, Sendable {
            /// The project's rules want it for the changed files.
            case required
            /// The project has no rules: a name of main's last commits.
            case usual
            /// Any other run: a focused one, a diagnostic.
            case extra
            /// A word of a newer etd.
            case unknown
        }

        enum State: String, Sendable {
            case passed, failed
            /// Exit 3: something it needs was missing.
            case notRun = "not_run"
            /// Exit 4: the checkout changed while it ran.
            case changed
            /// Only another command than the rule's ran under this name.
            case otherCommand = "other_command"
            /// No run on this commit; `run` is one on an earlier commit.
            case older
            case missing
            /// A word of a newer etd: never shown as passed.
            case unknown

            /// It ran, whole, on this exact commit.
            var onTip: Bool { self == .passed || self == .failed }
        }

        var name: String
        var kind: Kind
        var state: State
        /// The word as etd sent it, for a state this app does not know.
        var word: String
        /// The run `state` is about; nil: missing.
        var run: CheckRun?
        /// Required: how to run it, and the changed files that need it.
        var how: String
        var files: [String]
        var more: Int
        /// What the delivery says of it: a claim, which changes no `state`.
        var said: String

        var id: String { name }

        enum CodingKeys: String, CodingKey {
            case name, state, run, how, files, more, said
            case kind = "class"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            kind = Kind(rawValue: try c.decodeIfPresent(String.self, forKey: .kind) ?? "") ?? .unknown
            word = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
            state = State(rawValue: word) ?? .unknown
            run = try c.decodeIfPresent(CheckRun.self, forKey: .run)
            how = try c.decodeIfPresent(String.self, forKey: .how) ?? ""
            files = try c.decodeIfPresent([String].self, forKey: .files) ?? []
            more = try c.decodeIfPresent(Int.self, forKey: .more) ?? 0
            said = try c.decodeIfPresent(String.self, forKey: .said) ?? ""
        }

        /// How it stands, in words, without times.
        var stateLine: String {
            switch state {
            case .passed: "passed on this commit"
            case .failed: "failed on this commit\(run.map { ", exit \($0.code)" } ?? "")"
            case .notRun: "did not run on this commit: something it needs was missing"
            case .changed: "no result: the checkout changed while it ran"
            case .otherCommand: "no result: only another command ran under this name\(run?.cmd.map { " (\($0))" } ?? "")"
            case .older: "no result on this commit; \(run.map { "\($0.code == 0 ? "passed" : "failed") on \(shortHash($0.commit))" } ?? "only on an earlier commit")"
            case .missing: "no result: not run on this commit"
            case .unknown: "unknown: \"\(word)\" is a word of a newer etd"
            }
        }

        /// "src/a.rs and 2 more".
        var filesLine: String {
            guard !files.isEmpty else { return "" }
            return files.joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
        }
    }

    /// What there is evidence for, each looked up on its own (etd
    /// `evidence::Stages`): none follows from another.
    struct Stages: Decodable, Hashable, Sendable {
        enum Verified: String, Sendable {
            case passed, failed, incomplete
            case nothingRequired = "nothing_required"
            case unknown
        }

        /// The required checks on `tip`'s exact tree.
        var verified: Verified
        /// Why `verified` is unknown.
        var why: String
        var accepted: BoardAccepted?
        /// Origin's main has `tip`, as that checkout last fetched it.
        var merged: Bool
        var mainTip: String
        /// The first release tag that has `tip`; empty: none.
        var release: String
        /// The newest release tag there; empty: none, or an older etd there.
        var lastRelease: String

        enum CodingKeys: String, CodingKey {
            case verified, why, accepted, merged, release
            case mainTip = "main_tip"
            case lastRelease = "last_release"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            verified = Verified(rawValue: try c.decodeIfPresent(String.self, forKey: .verified) ?? "") ?? .unknown
            why = try c.decodeIfPresent(String.self, forKey: .why) ?? ""
            accepted = try c.decodeIfPresent(BoardAccepted.self, forKey: .accepted)
            merged = try c.decodeIfPresent(Bool.self, forKey: .merged) ?? false
            mainTip = try c.decodeIfPresent(String.self, forKey: .mainTip) ?? ""
            release = try c.decodeIfPresent(String.self, forKey: .release) ?? ""
            lastRelease = try c.decodeIfPresent(String.self, forKey: .lastRelease) ?? ""
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, machine, project, branch, main, fork, from, tip, delivered, reviewed, commits, files, diff, cut, checks, usual
        case results, delivery, stages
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
        results = try c.decodeIfPresent([CheckResult].self, forKey: .results) ?? []
        delivery = try c.decodeIfPresent(BoardDelivery.self, forKey: .delivery)
        stages = try c.decodeIfPresent(Stages.self, forKey: .stages)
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

    /// The review's rows from etd's own results (Board #405): what the change
    /// needs (required, or usual where the project has no rules; a class of
    /// a newer etd too), and every other run apart. Nil: an older etd, whose
    /// `checks` and `usual` give `checkRows`.
    var evidence: (needed: [CheckResult], extra: [CheckResult])? {
        guard stages != nil || !results.isEmpty else { return nil }
        return (results.filter { $0.kind != .extra }, results.filter { $0.kind == .extra })
    }

    /// One stage of the work and what there is for it, each on its own.
    struct Stage: Hashable, Identifiable {
        enum Mark { case yes, no, unknown }

        var name: String
        var mark: Mark
        var text: String
        /// When, if etd says (the Accept).
        var at: UInt64? = nil

        var id: String { name }
    }

    /// Implemented, verified, accepted, merged, released. Nil: an older etd
    /// says nothing of them.
    var stageRows: [Stage]? {
        guard let stages else { return nil }
        let place = branch.isEmpty ? machine : "\(branch) on \(machine)"
        let implemented = Stage(name: "Implemented", mark: .yes,
                                text: "\(shortHash(tip)) on \(place)" + (moved ? ", delivered as \(shortHash(delivered))" : ""))
        let verified = switch stages.verified {
        case .passed: Stage(name: "Verified", mark: .yes, text: "every required check passed on this commit")
        case .failed: Stage(name: "Verified", mark: .no, text: "no: a required check failed on this commit")
        case .incomplete: Stage(name: "Verified", mark: .no, text: "not yet: a required check has no result on this commit")
        case .nothingRequired: Stage(name: "Verified", mark: .yes, text: "no check is required for these files")
        case .unknown: Stage(name: "Verified", mark: .unknown,
                             text: "the required checks are not known" + (stages.why.isEmpty ? "" : ": \(stages.why)"))
        }
        let accepted = if let accepted = stages.accepted {
            accepted.tip.isEmpty || accepted.tip == tip
                ? Stage(name: "Accepted", mark: .yes, text: "by you" + (accepted.tip.isEmpty ? "" : ", \(shortHash(accepted.tip))"), at: accepted.at)
                : Stage(name: "Accepted", mark: .unknown, text: "you accepted \(shortHash(accepted.tip)), not this commit", at: accepted.at)
        } else {
            Stage(name: "Accepted", mark: .no, text: "not accepted: a done is no Accept")
        }
        let trunk = main.isEmpty ? "main" : main
        let fetched = (machine.isEmpty ? "as last fetched" : "as \(machine) last fetched")
            + (stages.mainTip.isEmpty ? "" : " (\(shortHash(stages.mainTip)))")
        let merged = stages.merged
            ? Stage(name: "Merged", mark: .yes, text: "origin's \(trunk) has it, \(fetched)")
            : Stage(name: "Merged", mark: .no, text: "origin's \(trunk) does not have this commit, \(fetched)")
        let newest = stages.lastRelease.isEmpty || stages.lastRelease == stages.release ? "" : "; newest \(stages.lastRelease)"
        let released = if !stages.release.isEmpty {
            Stage(name: "Released", mark: .yes, text: "in the tag \(stages.release)\(newest). A tag is not a build that a device runs")
        } else if !stages.lastRelease.isEmpty {
            Stage(name: "Released", mark: .no, text: "in no release yet; newest \(stages.lastRelease)")
        } else {
            Stage(name: "Released", mark: .unknown, text: "no release tag known there")
        }
        return [implemented, verified, accepted, merged, released]
    }

    /// "2 passed · 1 unknown"; "No checks recorded" when there are none.
    /// From etd's results: "1 failed · 2 passed · 3 without a result on
    /// this commit · 4 other runs".
    var checksLine: String {
        if let evidence {
            let (needed, extra) = evidence
            let counts: [(String, (CheckResult.State) -> Bool)] = [
                ("failed", { $0 == .failed }), ("passed", { $0 == .passed }),
                ("without a result on this commit", { !$0.onTip && $0 != .unknown }), ("unknown", { $0 == .unknown }),
            ]
            var parts = counts.compactMap { word, has in
                let n = needed.filter { has($0.state) }.count
                return n == 0 ? nil : "\(n) \(word)"
            }
            if parts.isEmpty { parts.append(stages?.verified == .nothingRequired ? "No check required" : "No required check known") }
            if !extra.isEmpty { parts.append("\(extra.count) other run\(extra.count == 1 ? "" : "s")") }
            return parts.joined(separator: " · ")
        }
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
    /// The model Autopilot's agents start with (etd Board #460); nil or
    /// empty: each machine's default, or an etd up to 0.0.52.
    var model: String? = nil
    var agents: [BoardAgent]?
    var open: Int?
    var unread: Int?
    /// When the owner last had each session on a screen (Unix seconds); nil:
    /// etd is older than 0.0.52.
    var opened: [String: UInt64]? = nil
    /// The owner's read position in each project, Unix seconds of the
    /// Board's clock (Board #351); nil: an etd up to 0.0.53.
    var read: [String: UInt64]? = nil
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
    // overview: the tasks that wait for a date, soonest first (Board #450)
    var later: [BoardTask]? = nil
    // shot (etd Board #449): `png` or `jpeg`, and the bytes in base64
    var kind: String? = nil
    var data: String? = nil

    enum CodingKeys: String, CodingKey {
        case reply, error, agents, open, unread, tasks, task, messages, wake, machine, session, with, repos, changes, kind, data, later
        case review, autopilot, on, machines, approvals, next, confirms, children, opened, model, read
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
    /// `project` nil: etd's default (the caller's); `needs`: machine abilities.
    case add(title: String, body: String, forWho: BoardWho, project: String? = nil, needs: [String] = [])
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
    /// `on`: the machines its tasks may run on; empty: any.
    case allow(project: String, forWho: BoardWho?, perDay: Int, until: UInt64?, on: [String])
    case revoke(UInt32)
    /// Autopilot agents at a time on `machine` (etd Board #287): 1 by default,
    /// at most 8, 0 for none; answers `autopilot`.
    case slots(machine: String, slots: Int)
    /// Autopilot starts nothing on `machine` at these percents of its windows
    /// (etd Board #460); answers `autopilot`. An etd up to 0.0.52 refuses it.
    case autopilotLimits(machine: String, fiveHour: Int, weekly: Int)
    /// The model of Autopilot's agents (etd Board #460); empty: each
    /// machine's default. An etd up to 0.0.52 refuses it.
    case autopilotModel(String)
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
    /// One picture of task `id`'s delivery, by its hash (etd Board #449);
    /// answers `shot`. A Board up to etd 0.0.52 refuses it.
    case shot(UInt32, hash: String)
    /// Read up to these times in these projects (`""`: no project), on every
    /// device; at most `ReadPositions.most` (Board #351). A Board up to etd
    /// 0.0.53 refuses it.
    case read([String: UInt64])

    var json: String {
        let op: [String: Any]
        switch self {
        case .overview: op = ["op": "overview"]
        case .list(let all): op = ["op": "list", "all": all]
        case .show(let id): op = ["op": "show", "id": id]
        case .add(let title, let body, let forWho, let project, let needs):
            var task: [String: Any] = ["title": title, "body": body, "for": forWho]
            if let project { task["project"] = project }
            if !needs.isEmpty { task["needs"] = needs }
            op = ["op": "add", "task": task]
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
        case .allow(let project, let forWho, let perDay, let until, let on):
            var allow: [String: Any] = ["op": "allow", "project": project, "per_day": perDay]
            if let forWho { allow["for"] = forWho }
            if let until { allow["until"] = until }
            if !on.isEmpty { allow["on"] = on }
            op = allow
        case .revoke(let id): op = ["op": "revoke", "id": id]
        case .slots(let machine, let slots): op = ["op": "slots", "machine": machine, "slots": slots]
        case .autopilotLimits(let machine, let fiveHour, let weekly):
            op = ["op": "autopilot_limits", "machine": machine, "five_hour": fiveHour, "weekly": weekly]
        case .autopilotModel(let model): op = ["op": "autopilot_model", "model": model]
        case .confirm(let id, let yes, let what, let text):
            var confirm: [String: Any] = ["op": "confirm", "id": id, "yes": yes]
            if let what { confirm["what"] = what }
            if let text { confirm["text"] = text }
            op = confirm
        case .repos: op = ["op": "repos"]
        case .reposFix(let repo, let machine): op = ["op": "repos_fix", "repo": repo, "machine": machine]
        case .changes(let id, let since): op = ["op": "changes", "id": id, "since": since ?? ""]
        case .opened(let sessions): op = ["op": "opened", "sessions": sessions]
        case .shot(let id, let hash): op = ["op": "shot", "id": id, "hash": hash]
        case .read(let projects): op = ["op": "read", "projects": projects]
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
    /// Blocked until `until` (Unix seconds), then open again (Board #450).
    /// A Board up to etd 0.0.52 refuses it.
    case later(why: String, until: UInt64)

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
        case .later(let why, let until): ["do": "later", "why": why, "until": until]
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
