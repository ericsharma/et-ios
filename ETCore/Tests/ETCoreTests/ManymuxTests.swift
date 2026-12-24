import Testing
@testable import ETCore

@Suite struct ManymuxTests {
    @Test func idleLabels() {
        #expect(Manymux.idleLabel(seconds: 0) == "now")
        #expect(Manymux.idleLabel(seconds: 45) == "45s")
        #expect(Manymux.idleLabel(seconds: 750) == "12m")
        #expect(Manymux.idleLabel(seconds: 3 * 3600 + 5) == "3h")
        #expect(Manymux.idleLabel(seconds: 2 * 86400) == "2d")
    }

    @Test func splitCommand() {
        #expect(Manymux.splitCommand("claude") == ["claude"])
        #expect(Manymux.splitCommand("  vim  \"my file\" ") == ["vim", "my file"])
        #expect(Manymux.splitCommand("sh -c 'echo $HOME; ls'") == ["sh", "-c", "echo $HOME; ls"])
        #expect(Manymux.splitCommand(#"a\ b "" c"#) == ["a b", "", "c"])
        #expect(Manymux.splitCommand("   ") == [])
    }

    @Test func programName() {
        #expect(Manymux.programName("/usr/bin/claude --resume") == "claude")
        #expect(Manymux.programName("bash") == "bash")
        #expect(Manymux.programName("") == "")
    }

    /// What manymux makes of it, in its own test's words.
    @Test func sessionName() {
        #expect(Manymux.sessionName(" my session\u{7}") == "my-session")
        #expect(Manymux.sessionName("build-1_a.b") == "build-1_a.b")
        #expect(Manymux.sessionName("../etc/passwd") == "..etcpasswd")
        #expect(Manymux.sessionName("?!") == "")
    }

    @Test func cleanTitle() {
        #expect(Manymux.cleanTitle("✳ Fleet health check") == "Fleet health check")
        #expect(Manymux.cleanTitle("◐ ET iOS and OSX design audit") == "ET iOS and OSX design audit")
        #expect(Manymux.cleanTitle("⠂ Claude Code") == "Claude Code")
        #expect(Manymux.cleanTitle("~/nixos-config") == "~/nixos-config")
        #expect(Manymux.cleanTitle("zsh") == "zsh")
        #expect(Manymux.cleanTitle("✳") == "✳")
        #expect(Manymux.cleanTitle("") == "")
    }
}

@Suite struct MmCheckpointTests {
    /// `mm checkpoint show`, Dec 2026.
    static let show = """
    5 sessions, saved 3m ago
    shell a login shell in /home/eric
    claude /home/eric/.local/bin/claude --resume b1b586c3 in /home/eric/nixos-config
      exec sh -mc '"$@"; exec "${SHELL:-/bin/sh}" -l' sh /home/eric/.local/bin/claude --resume b1b586c3
    gmktec/shell a login shell in /home/eric
    trigkey/sweep claude Owner
    Autopilot
    1. look in /etc first
      indented line
    'quoted' "dq" in /home/eric
      exec sh -mc '"$@"; exec "${SHELL:-/bin/sh}" -l' sh claude 'Owner
    Autopilot
    1. look in /etc first
      indented line
    '\\''quoted'\\'' "dq"'
    mac-mini/claude claude --continue in /Users/ericsharma/et-ios
      exec sh -mc '"$@"; exec "${SHELL:-/bin/sh}" -l' sh claude --continue
    """

    @Test func parsesTargets() throws {
        let checkpoint = try #require(MmCheckpoint(show: Self.show))
        #expect(checkpoint.savedAgo == "3m")
        #expect(checkpoint.targets == ["shell", "claude", "gmktec/shell", "trigkey/sweep", "mac-mini/claude"])
        #expect(checkpoint.sessions.map(\.command) == ["a login shell", "claude --resume b1b586c3", "a login shell", "claude Owner …", "claude --continue"])
        #expect(checkpoint.missing(running: ["shell", "claude", "trigkey/sweep", "mac-mini/claude"]).map(\.target) == ["gmktec/shell"])
    }

    /// A count that doesn't match means a line was misread: nothing shown.
    @Test func countMustMatch() {
        #expect(MmCheckpoint(show: Self.show.replacingOccurrences(of: "5 sessions", with: "7 sessions")) == nil)
    }

    @Test func colouredAndEmpty() throws {
        let coloured = "\u{1B}[2m1 session, saved 1h ago\u{1B}[0m\n\u{1B}[1mgmktec/x\u{1B}[0m htop \u{1B}[2min /\u{1B}[0m\n"
        #expect(MmCheckpoint(show: coloured)?.targets == ["gmktec/x"])
        #expect(MmCheckpoint(show: coloured)?.sessions.first?.command == "htop")
        #expect(MmCheckpoint(show: "nothing has been checkpointed; `mm checkpoint save` writes one\n") == nil)
    }
}
