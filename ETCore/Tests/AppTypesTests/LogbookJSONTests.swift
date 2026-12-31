import Foundation
import Testing

/// Values, not only that it decodes: a wrong name gives nil or "" and no error.
@Suite struct LogbookJSONTests {
    /// The tokens by project, model, agent and machine (Board #451).
    @Test func usage() throws {
        let report = try TokenReport.decode(EtdJSON.text("logbook-usage"))
        #expect((report.since, report.now, report.task, report.replies) == (1_798_020_000, 1_798_624_800, 0, 812))
        #expect(report.total == TokenCounts(input: 4_100_000, cached: 3_900_000, output: 52_000))
        #expect(report.projects.map(\.name) == ["et-ios", "etd"])
        #expect(report.projects[0].tokens.cached == 2_900_000 && report.projects[0].replies == 600 && report.projects[0].transcripts == 4)
        #expect(report.models.map(\.name) == ["claude-opus-4-5", "gpt-5.2-codex"])
        #expect(report.agents.map(\.name) == ["claude", "codex"])
        #expect(report.machines.map(\.name) == ["mac-mini"])
        #expect(report.unreported.map(\.name) == ["grok"] && report.unreported[0].transcripts == 1)
        #expect(report.keepDays == 90)
        // An older etd's or a newer one's: what is missing is 0 or empty.
        let bare = try TokenReport.decode(#"{"since":5}"#)
        #expect(bare.since == 5 && bare.projects.isEmpty && bare.total == TokenCounts() && bare.keepDays == 0)
    }

    /// The search in what was said (etd 0.0.53, Board #445).
    @Test func search() throws {
        let page = try LogbookSearchPage.decode(EtdJSON.text("logbook-search"))
        #expect(page.hits.map(\.key) == ["hub/s-1", "laptop/s-2"])
        #expect(page.hits.map(\.turn) == ["u2", "turn-7@4096"])
        #expect(page.hits.map(\.time) == [1_766_650_600, 1_766_650_000])
        #expect(page.hits[0].snippet == "The relay test fails because the port is taken. I pick a free one…")
        #expect(page.hits[1].id == "laptop/s-2 turn-7@4096")
        #expect(page.next == "1766650000:3:laptop/s-2")
        // The last page has no `next`; an empty answer has no hits.
        let last = try LogbookSearchPage.decode(#"{"hits":[{"key":"hub/s-1"}]}"#)
        #expect(last.next == nil && last.hits[0].turn == "" && last.hits[0].time == 0)
        #expect(try LogbookSearchPage.decode("{}").hits.isEmpty)
    }

    @Test func overview() throws {
        let entry = try #require(try LogbookOverviewEntry.decode(EtdJSON.text("logbook-overview")).first)
        #expect(entry.key == "hub/s-1")
        #expect(entry.agent == "claude")
        #expect(entry.machine == "hub")
        #expect(entry.mm == "task-7")
        #expect(entry.headline == "Fix the build")
        #expect(entry.headlineFrom == "title")
        #expect(entry.asked == "Fix the build")
        #expect(entry.said == "Fixed.")
        #expect(entry.ask == "Push it?")
        #expect(entry.askID == "q1")
        #expect(entry.askYes)
        #expect(entry.state == "needs-you")
        #expect(entry.prompts == 3)
        // false is also what a missing field gives: only `friction` tells.
        #expect(!entry.trivial)
        #expect(entry.friction == ["correction": 1])
    }

    @Test func signals() throws {
        let signal = try #require(try LogbookSignal.decode(EtdJSON.text("logbook-signals")).first)
        #expect(signal.kind == "correction")
        #expect(signal.key == "hub/s-1")
        #expect(signal.turn == "u1")
        #expect(signal.time == 1_766_650_000)
        #expect(signal.excerpt == "No, that is wrong")
    }

    @Test func report() throws {
        let report = try LogbookReport.decode(EtdJSON.text("report"))
        #expect(report.id == "r-1")
        #expect(report.taken == 1_766_650_000)
        #expect(report.unassigned == ["hub/s-2"])
        #expect(report.proposals == [.init(kind: "merge", detail: "etd + et-link", why: "one repository")])
        let project = try #require(report.projects.first)
        #expect(project.id == "etd")
        #expect(project.name == "etd")
        #expect(project.goal == "Terminals from the phone")
        #expect(project.status == "active")
        #expect(project.sessions == [.init(key: "hub/s-1", role: "the build")])
        #expect(project.progress == "The build works.")
        #expect(project.done == ["Fixed the build"])
        #expect(project.now == "Waits for a push")
        #expect(project.next == ["Release"])
    }

    @Test func metaRun() throws {
        let run = try MetaRun.decode(EtdJSON.text("meta"))
        #expect(run.id == "m-1")
        #expect(run.taken == 1_766_650_000)

        let finding = try #require(run.findings.first)
        #expect(finding.id == "f1")
        #expect(finding.title == "cargo is not on PATH")
        #expect(finding.kind == "tool-error")
        #expect(finding.count == 4)
        #expect(finding.sessions == 3)
        let evidence = try #require(finding.evidence.first)
        #expect(evidence.key == "hub/s-1")
        #expect(evidence.turn == "u1")
        #expect(evidence.excerpt == "cargo: command not found")

        let proposal = try #require(finding.proposals.first)
        #expect(proposal.key == "f1/p1")
        #expect(proposal.route == "global")
        #expect(proposal.patch == "+Use nix.")
        #expect(proposal.why == "It says how.")
        #expect(proposal.expect == "No more failed calls")
        #expect(proposal.applied == ["hub"])
        let undo = try #require(proposal.undo.first)
        #expect(undo.machine == "hub")
        #expect(undo.path == "~/.claude/CLAUDE.md")
        #expect(undo.base == String(repeating: "cd", count: 32))
        #expect(undo.content == "Be brief.\n")
        #expect(proposal.targets == [.init(
            machine: "hub", path: "~/.claude/CLAUDE.md", route: "machine", base: String(repeating: "ab", count: 32),
            content: "Be brief.\nUse nix.\n", old: "Be brief.\n", after: "Use nix.")])

        let drift = try #require(run.drift.first)
        #expect(drift.id == "~/.claude/CLAUDE.md")
        #expect(drift.kind == "instructions")
        // null: that machine does not have the file.
        #expect(drift.machines == ["hub": String(repeating: "ab", count: 32), "laptop": nil])

        let followup = try #require(run.followup.first)
        #expect(followup.id == "f0/p0")
        #expect(followup.title == "Too long")
        #expect(followup.applied == 1_766_563_600)
        #expect(followup.machines == ["hub"])
        #expect(followup.kinds == ["correction"])
        #expect(followup.span == 86400)
        #expect(followup.before == 5)
        #expect(followup.after == 1)
        #expect(!followup.undone)
    }

    @Test func agentFiles() throws {
        let files = try AgentFile.decode(EtdJSON.text("agent-config"))
        #expect(files.map(\.id) == ["~/.claude/CLAUDE.md", "~/.claude/big.md"])
        let file = try #require(files.first)
        #expect(file.path == "~/.claude/CLAUDE.md")
        #expect(file.kind == "instructions")
        #expect(file.sha256 == String(repeating: "ab", count: 32))
        #expect(file.git)
        #expect(file.link == "/home/me/dotfiles/CLAUDE.md")
        #expect(file.content == "Be brief.\n")
        // Too big to send.
        #expect(files.last?.content == nil)
    }
}
