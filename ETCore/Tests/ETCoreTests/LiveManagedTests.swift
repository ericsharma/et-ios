import Foundation
import Testing
@testable import ETCore

/// plans/012's acceptance, as the page's rules meet it: a terminal and a
/// managed session side by side, a stale link, a start with no answer, a
/// model Pi rejects, a fork cancelled or on the wrong branch, no usage, and
/// a session that is not recorded.
@Suite struct LiveManagedTests {
    private static let managedCan = ["prompt", "steer", "follow_up", "stop", "answer", "answer_text", "dismiss", "close",
                                     "set_model", "set_thinking", "fork"]
    private static let opus = Live.Model(id: "anthropic/claude-opus-5-6", name: "Claude Opus 5.6", provider: "anthropic", window: 200_000)
    private static let sonnet = Live.Model(id: "anthropic/claude-sonnet-5-6", name: "Claude Sonnet 5.6", provider: "anthropic")
    private static let gpt = Live.Model(id: "openai/gpt-x", name: "GPT X", provider: "openai", window: 400_000)

    private func managed(_ state: String = "idle", can: [String] = managedCan, sessionId: String = "s1", leaf: String? = "l9",
                         withheld: Bool = false, failed: String? = nil, notice: Live.Notice? = nil, total: Live.Total? = nil,
                         tools: [Live.Tool] = [], forks: [Live.ForkPoint] = [.init(entry: "e1", text: "Fix the login"),
                                                                             .init(entry: "e2", text: "Now the tests")],
                         commands: [Live.Command] = []) -> Live.Snapshot {
        Live.Snapshot(machine: "trigkey",
                      session: Live.Session(instance: "m1", generation: 1, agent: "pi", mmSession: "", sessionId: sessionId,
                                            state: state, can: can, withheld: withheld, managed: "managed/0a1b2c3d"),
                      cwd: "/home/me/app", failed: failed, leaf: leaf, model: Self.opus.id, tools: tools, commands: commands,
                      thinking: "medium", levels: ["off", "medium", "high"], models: [Self.opus, Self.sonnet, Self.gpt],
                      forks: forks, total: total, notice: notice)
    }

    private func terminal(_ state: String = "idle") -> Live.Snapshot {
        Live.Snapshot(machine: "trigkey",
                      session: Live.Session(instance: "t1", generation: 1, agent: "pi", mmSession: "fix-login", sessionId: "s0",
                                            state: state, can: ["prompt", "steer", "follow_up", "stop", "answer"]))
    }

    private let tool = Live.Tool(id: "t1", name: "bash", title: "cargo test", state: "running", lines: 12, started: .now)

    // MARK: - Names and links

    @Test func onlyAManagedNameHasASlash() {
        #expect(Live.isManaged("managed/0a1b2c3d"))
        for name in ["managed/0A1B2C3D", "managed/0a1b2c3", "managed/0a1b2c3d4", "managed/../etc0", "managed/", "fix-login",
                     "x/managed/0a1b2c3d", "managed/0a1b2c3g"] {
            #expect(!Live.isManaged(name), "\(name)")
        }
    }

    @Test func aLinkToAManagedSessionOpensItsPageOnly() {
        let link = AppRoute.session(machine: "trigkey", session: "managed/0a1b2c3d")
        #expect(AppRoute(url: link.url) == link)
        #expect(AppRoute(url: AppRoute.logbook(machine: "trigkey", session: "managed/0a1b2c3d").url)
                == .logbook(machine: "trigkey", session: "managed/0a1b2c3d"))
        #expect(AppRoute.agent("trigkey/managed/0a1b2c3d")?.session == "managed/0a1b2c3d")
        #expect(AppRoute(push: ["manymux": ["machine": "trigkey", "session": "managed/0a1b2c3d"]])
                == .session(machine: "trigkey", session: "managed/0a1b2c3d"))
        // Any other slash stays out.
        for link in ["et://session?machine=trigkey&session=managed/../../x", "et://session?machine=managed/0a1b2c3d&session=x",
                     "et://logbook?machine=a&session=managed/0a1b2c3d/x"] {
            #expect(URL(string: link).flatMap(AppRoute.init(url:)) == nil, "\(link)")
        }
    }

    @Test func sideBySideEachKeepsItsOwnWords() {
        let pi = terminal("busy")
        let managed = managed("busy", tools: [tool])
        #expect(pi.session.name == "fix-login")
        #expect(managed.session.name == "managed/0a1b2c3d")
        // A managed session's queue goes nowhere near a terminal.
        var queued = managed
        queued.pending = true
        #expect(!queued.stopNote.contains("terminal"))
        var piQueued = pi
        piQueued.pending = true
        #expect(piQueued.stopNote.contains("terminal"))
        // Detached: only the terminal session points to its terminal.
        #expect(terminal("detached").offer == .none("etd hears nothing from it now. Open the terminal to type to it."))
        #expect(self.managed("detached").offer == .none("etd hears nothing from it now."))
        // The terminal Pi has none of the managed controls.
        #expect(!pi.choosesModel && !pi.choosesThinking)
        guard case .unavailable = pi.forkPlan(at: .init(entry: "e1", text: "x"), before: [], pageLeaf: nil, branch: nil) else {
            Issue.record("a terminal Pi forked")
            return
        }
    }

    // MARK: - Start

    @Test func aStartWithNoAnswerIsAskedAgainWithTheSameIdOnly() async {
        var asked = 0
        let session = managed().session
        let started = await Live.start(machine: "trigkey", pause: { _ in }) {
            asked += 1
            if asked < 3 { throw Live.Failure.link("timed out") }
            return session
        }
        #expect(started == .started(session))
        #expect(asked == 3)
        // No answer at all: uncertain, never a fourth start.
        asked = 0
        let lost = await Live.start(machine: "trigkey", pause: { _ in }) { () async throws -> Live.Session in
            asked += 1
            throw Live.Failure.link("timed out")
        }
        #expect(lost == .uncertain("timed out"))
        #expect(asked == 3)
    }

    @Test func aRefusedStartSaysWhy() async {
        let off = await Live.start(machine: "trigkey", pause: { _ in }) { () async throws -> Live.Session in
            throw Live.Failure.refused(code: "off", message: "managed sessions are off")
        }
        #expect(off == .refused("Managed Pi is off on trigkey. Turn it on there with: etd agents managed on"))
        // After a restart of etd the same id started something before it:
        // nothing again.
        let gone = await Live.start(machine: "trigkey", pause: { _ in }) { () async throws -> Live.Session in
            throw Live.Failure.refused(code: "gone", message: "")
        }
        guard case .refused(let why) = gone, why.contains("Nothing started again") else { Issue.record("\(gone)"); return }
    }

    @Test func whyAMachineStartsNone() {
        #expect(Live.Managed(ready: true).whyNot(on: "trigkey") == nil)
        #expect(Live.Managed(ready: false, why: "off").whyNot(on: "trigkey")?.contains("etd agents managed on") == true)
        #expect(Live.Managed(ready: false, why: "no_extension").whyNot(on: "trigkey")?.contains("setup pi --write") == true)
    }

    @Test func afterAHostRestartNothingRunsByItself() {
        let interrupted = Live.ManagedSession(name: "managed/0a1b2c3d", sessionId: "s1", cwd: "/home/me/app", state: "interrupted",
                                              resumable: true, started: .now)
        #expect(!interrupted.running)
        #expect(interrupted.endedNote?.contains("Nothing runs again by itself") == true)
        #expect(Live.ManagedSession(name: "managed/0a1b2c3d", sessionId: "s1", cwd: "/", state: "running", started: .now).endedNote == nil)
    }

    // MARK: - Models, thinking, usage

    @Test func modelsAndLevelsOnlyWhileIdleAndOffered() {
        #expect(managed().choosesModel && managed().choosesThinking)
        #expect(!managed("busy", tools: [tool]).choosesModel)
        #expect(!managed(can: ["prompt"]).choosesModel)
        #expect(!managed("detached").choosesThinking)
        #expect(managed().currentModel == Self.opus)
    }

    @Test func aSwitchSaysTheProviderAndLeavesTheCostUnknown() {
        let same = Live.ModelChange(from: Self.opus, to: Self.sonnet, machine: "trigkey")
        #expect(!same.providerChanges)
        #expect(same.details.contains("Provider: anthropic, as now."))
        let other = Live.ModelChange(from: Self.opus, to: Self.gpt, machine: "trigkey")
        #expect(other.providerChanges)
        #expect(other.details.contains("anthropic → openai"))
        #expect(other.details.contains("Billing: unknown"))
        #expect(!other.details.contains("$"))
        let unknown = Live.ModelChange(from: nil, to: Self.gpt, machine: "trigkey")
        #expect(unknown.providerChanges)
        #expect(unknown.details.contains("cannot say if the provider changes"))
    }

    @Test func theModelChangesOnlyWhenPiConfirms() {
        var setting = LiveSetting(kind: .model(Self.gpt.id))
        // Sent: still asking, and the page shows the model Pi reports.
        setting.take(.answered(Live.Command(id: "c1", kind: "set_model", state: "sent")))
        #expect(setting.status == .asking)
        #expect(setting.note?.contains("Asking Pi") == true)
        setting.follow(Live.Command(id: "c1", kind: "set_model", state: "done"))
        #expect(setting.status == .done)
        #expect(setting.note == nil)
    }

    @Test func aRejectedModelChangesNothing() {
        var setting = LiveSetting(kind: .model("openai/gone"))
        setting.take(.answered(Live.Command(id: "c1", kind: "set_model", state: "refused", why: "no_model")))
        #expect(setting.status == .refused("Pi does not offer that model now. Nothing changed."))
        var lost = LiveSetting(kind: .thinking("high"))
        lost.take(.uncertain("timed out"))
        guard case .uncertain = lost.status else { Issue.record("\(lost.status)"); return }
    }

    @Test func missingUsageStaysUnknown() {
        #expect(managed().totalLabel == nil)
        let used = managed(total: Live.Total(input: 95_000, output: 4_200, cacheRead: 74_000, cacheWrite: 0))
        #expect(used.totalLabel == "95k in · 4k out · 74k read from cache")
    }

    @Test func anUnavailableProviderOffersAChoiceAndSwitchesNothing() {
        let failed = managed(failed: "529 overloaded")
        #expect(failed.trouble == Live.Trouble(text: "The last run failed: 529 overloaded", offersModels: true))
        // The model stays what Pi says.
        #expect(failed.model == Self.opus.id)
        // While it works, or where Pi offers no models: no switch offered.
        #expect(managed("busy", failed: "x", tools: [tool]).trouble == nil)
        #expect(managed(can: ["prompt"], failed: "x").trouble?.offersModels == false)
        let error = managed(notice: Live.Notice(level: "error", text: "No API key for openai", at: .now))
        #expect(error.trouble?.text == "No API key for openai")
        #expect(managed(notice: Live.Notice(level: "warning", text: "retrying", at: .now)).trouble == nil)
    }

    // MARK: - Fork

    private let first = Live.OwnerMessage(entry: "e1", text: "Fix the login")
    private let second = Live.OwnerMessage(entry: "e2", text: "Now the tests")

    @Test func aForkPreviewSaysWhatItKeepsAndShares() {
        guard case .ready(let preview) = managed().forkPlan(at: second, before: [first], pageLeaf: "l9", branch: "main") else {
            Issue.record("no fork")
            return
        }
        #expect(preview.entry == "e2")
        #expect(preview.draft == "Now the tests")
        #expect(preview.inherited == ["Fix the login"])
        #expect(preview.notes.contains { $0.contains("/home/me/app, on main") && $0.contains("no edit is taken back") })
        #expect(preview.notes.contains { $0.contains("Nothing is sent until you send it") })
        #expect(preview.notes.contains { $0.contains("original conversation stays") })
    }

    @Test func aForkOnTheWrongBranchIsNotOffered() {
        // The page shows another branch than Pi's.
        guard case .unavailable(let why) = managed().forkPlan(at: second, before: [first], pageLeaf: "other", branch: nil) else {
            Issue.record("forked from another branch")
            return
        }
        #expect(why.contains("another branch"))
        // The message is not on Pi's branch.
        guard case .unavailable = managed(forks: [.init(entry: "e1", text: "x")]).forkPlan(at: second, before: [first],
                                                                                          pageLeaf: nil, branch: nil) else {
            Issue.record("forked from a message that is not on the branch")
            return
        }
    }

    @Test func noForkWhileItWorksOrWhenNotRecorded() {
        guard case .unavailable = managed("busy", tools: [tool]).forkPlan(at: first, before: [], pageLeaf: nil, branch: nil),
              case .unavailable(let why) = managed(withheld: true).forkPlan(at: first, before: [], pageLeaf: nil, branch: nil),
              case .unavailable = managed(can: ["prompt"]).forkPlan(at: first, before: [], pageLeaf: nil, branch: nil) else {
            Issue.record("offered a fork")
            return
        }
        #expect(why.contains("not recorded"))
    }

    @Test func aCancelledForkLeavesTheSource() {
        var setting = LiveSetting(kind: .fork(entry: "e2"))
        setting.take(.answered(Live.Command(id: "c1", kind: "fork", state: "refused", why: "cancelled")))
        #expect(setting.status == .refused("Pi cancelled it. Nothing changed."))
        // Same conversation: no fork happened.
        #expect(!managed().forked(after: Live.Command(id: "c1", kind: "fork", state: "refused"), from: "s1"))
        // Done, and Pi went on in another conversation.
        #expect(managed(sessionId: "s2").forked(after: Live.Command(id: "c1", kind: "fork", state: "done"), from: "s1"))
    }

    @Test func bothDirectionsOfAFork() {
        let source = Live.ManagedSession(name: "managed/0a1b2c3d", sessionId: "s1", cwd: "/home/me/app", state: "forked",
                                         resumable: true, started: .now)
        let fork = Live.ManagedSession(name: "managed/0a1b2c3d", sessionId: "s2", cwd: "/home/me/app",
                                       source: Live.Source(sessionId: "s1", entry: "e2"), state: "running", instance: "m1",
                                       started: .now)
        let list = Live.Managed(ready: true, sessions: [fork, source])
        #expect(list.forks(of: "s1") == [fork])
        #expect(list.session(id: "s2")?.source?.sessionId == "s1")
        #expect(list.session(named: "managed/0a1b2c3d") == fork)
        #expect(list.session(id: "s1")?.resumable == true)
    }

    @Test func theNewCommandsCarryNoTextButTheAnswer() {
        #expect(Live.Order.setModel("x").text == nil)
        #expect(Live.Order.fork(entry: "e1").text == nil)
        #expect(Live.Order.answerText(question: "q", text: "fix-login").text == "fix-login")
        #expect(Live.Order.fork(entry: nil).action == .fork)
        #expect(Live.Order.close.action.rawValue == "close")
        #expect(Live.Order.setThinking("high").action.rawValue == "set_thinking")
    }
}
