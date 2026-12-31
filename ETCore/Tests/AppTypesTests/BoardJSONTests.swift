import ETCore
import Foundation
import Testing

/// Values, not only that it decodes: most fields are optional, so a wrong
/// name gives nil and no error.
@Suite struct BoardJSONTests {
    private func reply(_ kind: String) throws -> BoardReply {
        let replies = try JSONDecoder().decode([BoardReply].self, from: Data(EtdJSON.text("board").utf8))
        return try #require(replies.first { $0.reply == kind }, "no \(kind) in board.json")
    }

    /// Task 7 of the examples has every field.
    private func check(_ task: BoardTask) {
        #expect(task.id == 7)
        #expect(task.title == "Fix the build")
        #expect(task.body == "It fails on **main**.")
        #expect(task.project == "etd")
        #expect(task.forWho == "anyone")
        #expect(task.status.state == "doing")
        #expect(task.status.by == "hub/task-7")
        #expect(task.status.since == 1_766_650_005)
        #expect(task.by == "you")
        #expect(task.created == 1_766_650_000)
        #expect(task.updated == 1_766_650_060)
        #expect(task.refs == ["docs/PLAN.md#M1"])
        #expect(task.notes == [BoardNote(by: "hub/task-7", at: 1_766_650_009, text: "Found it.", shell: "laptop")])
        #expect(task.auto == true)
        #expect(task.priority == true)
        #expect(task.branch == "task/7")
        #expect(task.needs == ["macos", "xcode"])
        #expect(task.parent == BoardParent(by: "hub/main", task: 3, ended: true))
        #expect(task.shell == "laptop")
        #expect(task.saidBy == "a shell on laptop, not confirmed")
        #expect(task.reviewed == "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d")
        #expect(task.after == [3])
        #expect(task.budget == BoardBudget(calls: 12, limitCalls: 400, limitSecs: 10_800, started: 1_766_650_005, claudeSession: "s-1", model: "opus"))
    }

    private func check(_ messages: [BoardMessage]?) {
        #expect(messages == [BoardMessage(id: 4, from: "you", to: "hub/task-7", task: 7, text: "Use Rust 1.99.",
                                          at: 1_766_650_000, read: 1_766_650_001, shell: "laptop")])
    }

    /// What a running session's folder changed (Board #448), as etd's
    /// fixture has it.
    @Test func folderChanges() throws {
        let changes = try JSONDecoder().decode(FolderChanges.self, from: Data(EtdJSON.text("folder-changes").utf8))
        #expect(changes.folder == "/home/eric/et-ios-slot-2")
        #expect(changes.why.isEmpty)
        #expect(changes.top == "/home/eric/et-ios-slot-2")
        #expect(changes.branch == "main")
        #expect(changes.head == "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19")
        #expect(changes.began == 1_766_650_000)
        #expect(changes.sinceStart)
        #expect(changes.from == "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d")
        #expect(changes.commits == [BoardChanges.Commit(id: "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19", at: 1_766_650_300, subject: "feat: the build")])
        #expect(changes.files.map(\.path) == ["src/a.rs", "logo.png", "src/new.rs"])
        #expect(changes.files[1].added == nil && changes.files[1].removed == nil, "binary")
        #expect(changes.files[2].from == "src/old.rs")
        #expect(changes.diff.hasPrefix("diff --git a/src/a.rs"))
        #expect(!changes.cut)
        #expect((changes.uncommitted, changes.sinceBegan) == (2, 3))
        #expect(changes.others == ["shell"])
        #expect(changes.sizeLine == "3 files · +4 −1")
        // An older etd's answer, or a field left out: none.
        let bare = try JSONDecoder().decode(FolderChanges.self, from: Data(#"{"folder":"/w","why":"not in a git repository"}"#.utf8))
        #expect((bare.why, bare.files.count, bare.uncommitted) == ("not in a git repository", 0, 0))
    }

    @Test func overview() throws {
        let reply = try reply("overview")
        let mine = try #require(reply.forYou?.first)
        #expect(mine.id == 1)
        // The app added it: no shell.
        #expect(mine.saidBy == "you")
        // Neither field: nil, not an error.
        #expect(mine.after == nil)
        #expect(mine.budget == nil)
        #expect(mine.choices == nil)
        // An agent's question with choices (Board #447): the buttons, and
        // the text without the lines that etd adds for an older app.
        let question = try #require(reply.forYou?.first { $0.id == 2 })
        #expect(question.choices == ["ISO (Recommended)", "Locale"])
        #expect(question.agent == "hub/task-7")
        #expect(BoardQuestion.asks(forWho: question.forWho, state: question.status.state, choices: question.choices))
        #expect(BoardQuestion.text(question.body ?? "", choices: question.choices ?? []) == "For the logs.")
        #expect(BoardQuestion.ordered(question.choices ?? []).map(BoardQuestion.label) == ["ISO", "Locale"])
        let review = try #require(reply.review?.first)
        #expect(review.id == 2)
        #expect(review.status.delivery == "Branch task/7, tests pass.")
        #expect(review.status.at == 1_766_650_000)
        #expect(review.status.tip == "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19")
        #expect(reply.confirms == [BoardConfirm(id: 1, what: "Autopilot on (from a shell on laptop)",
                                                text: "Every line of it.", asked: 1_766_650_000)])
        #expect(reply.autopilot == AutopilotSummary(on: true, running: 1, free: 2))
        #expect(reply.open == 5)
        #expect(reply.unread == 2)
        let agent = try #require(reply.agents?.first)
        #expect(agent.name == "hub/task-7")
        #expect(agent.machine == "hub")
        #expect(agent.session == "task-7")
        #expect(agent.project == "etd")
        #expect(agent.seen == 1_766_650_000)
        #expect(agent.state == "needs-you")
        #expect(agent.about == "Bash: git push origin main")
        #expect(agent.doing.map(\.id) == [7])
        #expect(agent.doing.map(\.title) == ["Fix the build"])
        #expect(reply.opened == ["hub/task-7": 1_766_650_003])
        #expect(reply.read == ["": 1_766_640_000, "etd": 1_766_650_001])
    }

    /// Several questions on one task (Board #455): each with its choices,
    /// the text without etd's lines for an older app, one answer for all.
    @Test func severalQuestions() throws {
        let reply = try reply("overview")
        let task = try #require(reply.forYou?.first { $0.id == 3 })
        let questions = try #require(task.questions)
        #expect(questions == [BoardAsk(text: "Which date format?", choices: ["ISO (Recommended)", "Locale"]),
                              BoardAsk(text: "Where do the logs go?", choices: ["stdout", "A file (Recommended)", "Both"])])
        #expect(task.choices == nil && BoardQuestion.asks(forWho: task.forWho, state: task.status.state, questions: questions.count))
        #expect(BoardQuestion.text(task.body ?? "", questions: questions.map { ($0.text, $0.choices) }) == "For the new logger.")
        #expect(BoardQuestion.answer(questions.map(\.text), picked: ["ISO (Recommended)", "A file (Recommended)"])
            == "1. Which date format? ISO\n2. Where do the logs go? A file")
        // An older etd: none, and the lines stay in the text.
        let one = try #require(reply.forYou?.first { $0.id == 1 })
        #expect(one.questions == nil)
    }

    /// A task that waits for a date, and one that came back (Board #450):
    /// the one in `later`, out of For you; the other first there.
    @Test func laterAndBack() throws {
        let reply = try reply("overview")
        let later = try #require(reply.later?.first)
        #expect(later.id == 23 && later.status.state == "blocked" && later.status.why == "uploads need it from April")
        #expect(later.waitsUntil == 1_801_490_400)
        #expect(reply.forYou?.contains { $0.id == 23 } == false)
        #expect(reply.forYou?.first?.back == 1_766_650_030)
        #expect(reply.forYou?.first?.waitsUntil == nil)
        // A date counts only while the task is blocked.
        var opened = later
        opened.status.state = "open"
        #expect(opened.waitsUntil == nil)
        let json = BoardOp.change(23, .later(why: "", until: 1_801_490_400)).json
        #expect(json.contains(#""do":"later""#) && json.contains(#""until":1801490400"#))
    }

    /// etd's `NewTask`: project and needs only when given.
    @Test func addOp() throws {
        let plain = try JSONSerialization.jsonObject(with: Data(BoardOp.add(title: "T", body: "", forWho: "anyone").json.utf8)) as? NSDictionary
        #expect(plain?["op"] as? NSDictionary == ["op": "add", "task": ["title": "T", "body": "", "for": "anyone"]])
        let full = try JSONSerialization.jsonObject(with: Data(BoardOp.add(title: "T", body: "b", forWho: "you", project: "etd", needs: ["xcode"]).json.utf8)) as? NSDictionary
        #expect(full?["op"] as? NSDictionary == ["op": "add", "task": ["title": "T", "body": "b", "for": "you", "project": "etd", "needs": ["xcode"]]])
    }

    /// etd's `Op::Allow`: `on` only when it names machines.
    @Test func allowOp() throws {
        let some = try JSONSerialization.jsonObject(with: Data(BoardOp.allow(project: "etd", forWho: "anyone", perDay: 2, until: nil, on: ["mac-mini"]).json.utf8)) as? NSDictionary
        #expect(some?["op"] as? NSDictionary == ["op": "allow", "project": "etd", "for": "anyone", "per_day": 2, "on": ["mac-mini"]])
        let any = try JSONSerialization.jsonObject(with: Data(BoardOp.allow(project: "etd", forWho: nil, perDay: 2, until: 9, on: []).json.utf8)) as? NSDictionary
        #expect(any?["op"] as? NSDictionary == ["op": "allow", "project": "etd", "per_day": 2, "until": 9])
    }

    /// As etd's test reads it (`the_newest_opened_time_of_any_device_counts`).

    @Test func openedOp() throws {
        let json = try JSONSerialization.jsonObject(with: Data(BoardOp.opened(["hub/a": 999_990]).json.utf8)) as? NSDictionary
        #expect(json == ["by": ["kind": "you"], "op": ["op": "opened", "sessions": ["hub/a": 999_990]]])
    }

    /// As etd's test reads it (`the_newest_read_position_of_any_device_counts`).
    @Test func readOp() throws {
        let json = try JSONSerialization.jsonObject(with: Data(BoardOp.read(["etd": 999_990, "": 999_980]).json.utf8)) as? NSDictionary
        #expect(json == ["by": ["kind": "you"], "op": ["op": "read", "projects": ["etd": 999_990, "": 999_980]]])
    }

    /// What "Since you left" takes of etd's own tasks (Board #351).
    @Test func catchUpFacts() throws {
        let overview = try reply("overview")
        let tasks = try #require(try reply("tasks").tasks)
        let all: [BoardTask] = (overview.forYou ?? []) + (overview.review ?? []) + (overview.later ?? []) + tasks
        let items = all.flatMap { CatchUp.items($0.catchUp) }
        let now: UInt64 = 1_766_650_100
        let ids = CatchUp.groups(items, read: [:], now: now).flatMap(\.items).map(\.id)
        // #2 asks with choices, #3 with several questions; #1 has none; #23
        // waits for its date. #14's delivery is its status's words only;
        // the review's #2 is another task of the same number.
        #expect(ids.filter { $0.hasPrefix("question:") } == ["question:2", "question:3"])
        #expect(Set(ids.filter { !$0.hasPrefix("question:") })
            == ["delivered:2:1766650000", "delivered:14:1766650000", "delivered:16:1766650000", "accepted:16:1766650050"])
        let three = try #require(overview.forYou?.first { $0.id == 3 }?.catchUp)
        #expect(three.question.hasSuffix("(and 1 more)") && three.project == "etd")
        let fourteen = try #require(tasks.first { $0.id == 14 }?.catchUp)
        #expect(fourteen.deliveredAt == 1_766_650_000 && fourteen.summary == "Branch task/7, tests pass.")
    }

    /// The failed checks of a delivery, as its review shows them.
    @Test func failedChecks() throws {
        let changes = try #require(try reply("changes").changes)
        let failed = changes.evidence?.needed.filter { $0.state == .failed }.map(\.name) ?? []
        #expect(!failed.isEmpty)
        #expect(changes.failedChecks == failed)
    }

    @Test func autopilot() throws {
        let reply = try reply("autopilot")
        #expect(reply.on == true)
        #expect(reply.machines == [AutopilotMachine(
            machine: "hub", slots: 2, running: [7],
            fiveHour: BoardUsage(used: 41.5, resets: 1_766_653_600), weekly: BoardUsage(used: 80, resets: 1_766_653_600),
            pausedUntil: 1_766_653_600, why: "weekly limit", abilitiesText: "macOS, arm64",
            fiveHourCeiling: 90, weeklyCeiling: 75)])
        #expect(reply.approvals == [AutopilotApproval(id: 3, project: "etd", forWho: "anyone", perDay: 4,
                                                      until: 1_766_736_400, usedToday: 1, on: ["hub"])])
        #expect(reply.next == 8)
        #expect(reply.nextWhy == "#8 needs xcode")
        #expect(reply.model == "opus")
    }

    /// Board #460's ops, as etd's `Op` reads them.
    @Test func autopilotSettingOps() throws {
        let ops: [(BoardOp, NSDictionary)] = [
            (.slots(machine: "hub", slots: 2), ["op": "slots", "machine": "hub", "slots": 2]),
            (.autopilotLimits(machine: "hub", fiveHour: 90, weekly: 75),
             ["op": "autopilot_limits", "machine": "hub", "five_hour": 90, "weekly": 75]),
            (.autopilotModel(""), ["op": "autopilot_model", "model": ""]),
        ]
        for (op, want) in ops {
            let json = try JSONSerialization.jsonObject(with: Data(op.json.utf8)) as? NSDictionary
            #expect(json == ["by": ["kind": "you"], "op": want])
        }
    }

    @Test func everyStatus() throws {
        let tasks = try #require(try reply("tasks").tasks)
        let byState = Dictionary(uniqueKeysWithValues: tasks.map { ($0.status.state, $0.status) })
        // A state that etd adds shows here first.
        #expect(Set(byState.keys) == ["open", "starting", "waiting", "doing", "review", "blocked", "done", "dropped"])
        #expect(Set(byState.values.filter(\.closed).map(\.state)) == ["done", "dropped"])
        #expect(Set(byState.values.filter(\.held).map(\.state)) == ["doing", "starting"])
        #expect(byState["waiting"]?.waits == "starts when laptop is back")
        #expect(byState["blocked"]?.why == "needs a login")
        #expect(byState["starting"]?.by == "hub/task-7")
    }

    @Test func oneTask() throws {
        let reply = try reply("task")
        check(try #require(reply.task))
        check(reply.messages)
        #expect(reply.children == [BoardChild(id: 9, title: "Look at the log", state: "working")])
    }

    @Test func answersToAChange() throws {
        check(try #require(try reply("changed").task))
        check(try reply("inbox").messages)
        #expect(try reply("told").wake == "typed into hub/task-7")
        let started = try reply("started")
        #expect(started.machine == "hub")
        #expect(started.session == "task-7")
        #expect(started.with == [8, 9])
        #expect(try reply("error").error == "no task #99")
    }

    /// The examples' branch moved after its delivery, and was rebased after
    /// the owner's last look.
    @Test func changes() throws {
        let changes = try #require(try reply("changes").changes)
        let tip = "5e6f708192a3b4c5d6e7f8091a2b3c4d1a2b3c4d"
        #expect((changes.id, changes.machine, changes.project, changes.branch, changes.main) == (7, "hub", "etd", "task-7", "main"))
        #expect(changes.fork == "0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d")
        #expect(changes.from == "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d")
        #expect(changes.tip == tip)
        #expect(changes.delivered == "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19")
        #expect(changes.reviewed == changes.from)
        #expect(changes.moved)
        #expect(changes.sinceWhy == "not on task-7 any more: it was rebased")
        #expect(changes.commits == [BoardChanges.Commit(id: tip, at: 1_766_650_000, subject: "fix: the build")])
        #expect(changes.files == [BoardChanges.File(path: "src/a.rs", from: "src/old.rs", added: 3, removed: 1),
                                  BoardChanges.File(path: "logo.png", from: nil, added: nil, removed: nil)])
        #expect(changes.diff.hasPrefix("diff --git a/src/old.rs b/src/a.rs\n"))
        #expect(changes.cut)
        #expect(changes.checks == [BoardChanges.CheckRun(commit: tip, name: "cargo test", code: 0, at: 1_766_650_000, secs: 42,
                                                      by: "hub/task-7", tail: "test result: ok. 12 passed", cmd: "cargo test")])
        #expect(changes.usual == ["cargo test", "cargo clippy"])
        #expect(changes.checkRows.map(\.state) == [.passed, .unknown])
    }

    @Test func repositories() throws {
        let repo = try #require(try reply("repos").repos?.first)
        #expect(repo.name == "etd")
        #expect(repo.origin == "github.com/me/etd")
        #expect(repo.checkouts.map(\.state) == ["split", "unpushed", "changed", "off_origin", "blind", "behind", "level"])
        #expect(repo.checkouts.first == BoardCheckout(
            machine: "hub", name: "etd", state: "split", text: "what it is", why: "why not", seen: 1_766_650_000,
            since: 1_766_649_940, agents: ["hub/task-7"], task: 7, fix: true))
        #expect(repo.checkouts.filter(\.level).count == 1)
        #expect(repo.checkouts.filter(\.blind).count == 1)
    }

    /// The words shown go with the answer, exactly (etd Board #297); a push
    /// has only `what`.
    @Test func aConfirmSaysWhatItShowed() throws {
        func op(_ op: BoardOp) throws -> [String: Any] {
            let ask = try #require(try JSONSerialization.jsonObject(with: Data(op.json.utf8)) as? [String: Any])
            return try #require(ask["op"] as? [String: Any])
        }
        let shown = BoardConfirm(id: 1, what: "Autopilot on (from a shell on laptop)", asked: 0)
        let yes = try op(shown.answer(yes: true))
        #expect(yes["op"] as? String == "confirm" && yes["id"] as? Int == 1 && yes["yes"] as? Bool == true)
        #expect(yes["what"] as? String == shown.what)
        #expect(yes["text"] as? String == "")
        let cut = BoardConfirm(id: 2, what: "note #5", text: " Every line\nof it. ", asked: 0)
        #expect(try op(cut.answer(yes: false))["text"] as? String == " Every line\nof it. ")
        let pushed = BoardConfirm.what(push: "Confirm: Autopilot on (from a shell on laptop)?")
        let push = try op(.confirm(3, yes: true, what: pushed, text: nil))
        #expect(push["what"] as? String == "Autopilot on (from a shell on laptop)")
        #expect(push["text"] == nil)
        #expect(BoardConfirm.what(push: "Autopilot on") == nil)
        #expect(try op(.confirm(4, yes: true, what: nil, text: nil)).keys.sorted() == ["id", "op", "yes"])
    }
}
