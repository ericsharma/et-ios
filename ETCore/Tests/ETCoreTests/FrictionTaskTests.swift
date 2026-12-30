import Testing
@testable import ETCore

/// Create Board Task… from the Logbook (plans/009 step 5).
@Suite struct FrictionTaskTests {
    @Test func evidenceWithLinks() {
        let body = FrictionTask.body(summary: "Tool denied: git push", evidence: [
            .init(machine: "trigkey", session: "claude", excerpt: "Bash: git push\nDenied by the owner"),
            .init(machine: "gmktec", session: nil, excerpt: "denied"),
        ])
        #expect(body == """
        From the Logbook: Tool denied: git push

        Evidence:
        - trigkey/claude: “Bash: git push Denied by the owner” ([transcript](et://logbook?machine=trigkey&session=claude))
        - gmktec: “denied”
        """)
    }

    @Test func noEvidence() {
        #expect(FrictionTask.body(summary: "Interrupted", evidence: []) == "From the Logbook: Interrupted")
    }

    @Test func atMostFiveAndHowManyMore() {
        let evidence = (1...8).map { FrictionTask.Evidence(machine: "trigkey", session: "s\($0)", excerpt: "e\($0)") }
        let lines = FrictionTask.body(summary: "x", evidence: evidence).split(separator: "\n")
        #expect(lines.filter { $0.hasPrefix("- trigkey/") }.count == 5)
        #expect(lines.last == "- and 3 more")
    }

    @Test func longExcerptsAreCut() {
        let body = FrictionTask.body(summary: "x", evidence: [.init(machine: "m", session: nil, excerpt: String(repeating: "a", count: 500))])
        #expect(body.contains("“" + String(repeating: "a", count: 199) + "…”"))
    }

    @Test func aNameThatIsNoSessionGetsNoLink() {
        let body = FrictionTask.body(summary: "x", evidence: [.init(machine: "trigkey", session: "../etc", excerpt: "e")])
        #expect(!body.contains("et://"))
    }

    @Test func projectOfARepository() {
        #expect(FrictionTask.project(repo: "/home/eric/et-ios") == "et-ios")
        #expect(FrictionTask.project(repo: "github.com/ericsharma/etd.git") == "etd")
        #expect(FrictionTask.project(repo: nil) == nil)
        #expect(FrictionTask.project(repo: "") == nil)
    }
}
