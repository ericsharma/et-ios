import Testing
@testable import ETCore

@Suite struct AgentLaunchTests {
    @Test func theFirstPromptIsAWordOrAnOption() {
        func command(_ agent: String, _ program: String, _ prompt: String) -> [String] {
            AgentLaunch.command(agent: agent, launch: [program], prompt: prompt)
        }
        #expect(command("claude", "claude", " fix the \"wake\" check\n") == ["claude", "fix the \"wake\" check"])
        #expect(command("codex", "codex", "fix it now") == ["codex", "fix it now"])
        #expect(command("grok", "grok", "fix it now") == ["grok", "fix it now"])
        #expect(command("gemini", "gemini", "fix it now") == ["gemini", "-i", "fix it now"])
        #expect(command("antigravity", "agy", "fix it now") == ["agy", "-i", "fix it now"])
        // It waits for a prompt.
        #expect(command("claude", "claude", " \n") == ["claude"])
        #expect(AgentLaunch.command(agent: "mine", launch: ["mine", "--fast"], prompt: "a b") == ["mine", "--fast", "a b"])
    }

    @Test func antigravityCanSkipItsPermissionPrompts() {
        func command(_ agent: String, _ program: String, _ prompt: String, skip: Bool) -> [String] {
            AgentLaunch.command(agent: agent, launch: [program], prompt: prompt, skipPermissions: skip)
        }
        #expect(AgentLaunch.canSkipPermissions(agent: "antigravity"))
        #expect(!AgentLaunch.canSkipPermissions(agent: "claude"))
        #expect(command("antigravity", "agy", "fix it now", skip: true) == ["agy", "--dangerously-skip-permissions", "-i", "fix it now"])
        #expect(command("antigravity", "agy", "", skip: true) == ["agy", "--dangerously-skip-permissions"])
        #expect(command("antigravity", "agy", "fix it now", skip: false) == ["agy", "-i", "fix it now"])
        // The others have no switch.
        #expect(command("claude", "claude", "fix it now", skip: true) == ["claude", "fix it now"])
    }

    @Test func aPromptIsNoSubcommandAndNoOption() {
        #expect(AgentLaunch.command(agent: "claude", launch: ["claude"], prompt: "update") == ["claude", " update"])
        #expect(AgentLaunch.command(agent: "claude", launch: ["claude"], prompt: "--version is wrong") == ["claude", " --version is wrong"])
        #expect(AgentLaunch.command(agent: "gemini", launch: ["gemini"], prompt: "- a list") == ["gemini", "-i", " - a list"])
    }

    @Test func aCommandLineSaysWhatItMustDo() {
        #expect(AgentLaunch.prompt(in: "agy -i fix the wake\n\ncheck", launch: ["agy"]) == "fix the wake check")
        #expect(AgentLaunch.prompt(in: "agy --dangerously-skip-permissions -i fix the wake", launch: ["agy"]) == "fix the wake")
        #expect(AgentLaunch.prompt(in: "agy --dangerously-skip-permissions", launch: ["agy"]) == nil)
        #expect(AgentLaunch.prompt(in: "agy --dangerously-skip-permissions --continue", launch: ["agy"]) == nil)
        #expect(AgentLaunch.prompt(in: "/usr/bin/codex it's \"late\"", launch: ["codex"]) == "it's \"late\"")
        #expect(AgentLaunch.prompt(in: "claude  update", launch: ["claude"]) == "update")
        #expect(AgentLaunch.prompt(in: "claude  - a list", launch: ["claude"]) == "- a list")
        #expect(AgentLaunch.prompt(in: "gemini -i  - a list", launch: ["gemini"]) == "- a list")
        #expect(AgentLaunch.prompt(in: "mine --fast do it", launch: ["mine", "--fast"]) == "do it")
        #expect(AgentLaunch.prompt(in: "claude", launch: ["claude"]) == nil)
        #expect(AgentLaunch.prompt(in: "claude --continue", launch: ["claude"]) == nil)
        #expect(AgentLaunch.prompt(in: "bash", launch: ["claude"]) == nil)
        #expect(AgentLaunch.prompt(in: "claude fix it", launch: []) == nil)
    }
}
