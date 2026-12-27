import Foundation
import Testing
@testable import ETCore

/// The six profiles that etd has (Vendor/etd's et-link fixture
/// agent-profiles.json, which EtLink's `agentProfiles` gives the app).
struct AgentMatchTests {
    static let profiles: [AgentMatch.Profile] = {
        struct Entry: Decodable {
            let id: String
            let processes: [String]
        }
        let file = (try? SharedTurnsTests.fixture("../agent-profiles.json")) ?? URL(fileURLWithPath: "/")
        let entries = (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))) ?? []
        return entries.map { AgentMatch.Profile(id: $0.id, processes: $0.processes) }
    }()

    static func match(currentCommand: String = "", command: String = "", name: String, title: String = "",
                      verified: String? = nil) -> String? {
        AgentMatch.index(in: profiles, currentCommand: currentCommand, command: command, name: name, title: title, verified: verified)
            .map { profiles[$0].id }
    }

    @Test func etdHasSix() {
        #expect(Self.profiles.map(\.id) == ["claude", "codex", "gemini", "grok", "antigravity", "pi"])
    }

    @Test func piRunsByItsProgram() {
        #expect(Self.match(currentCommand: "pi", name: "work") == "pi")
        #expect(Self.match(command: "pi", name: "work") == "pi")
        #expect(Self.match(command: "/usr/local/bin/pi --resume", name: "1") == "pi")
    }

    /// Words with "pi" in them are not Pi.
    @Test(arguments: ["pipeline", "Copilot", "pip-install", "pi-notes", "api", "spike"])
    func aWordIsNotPi(word: String) {
        #expect(Self.match(currentCommand: "zsh", command: "zsh", name: word, title: word) == nil)
        #expect(Self.match(command: word, name: "1") == nil)
    }

    @Test func aShellAboutPiIsAShell() {
        #expect(Self.match(currentCommand: "zsh", command: "zsh", name: "notes", title: "vim pi.md") == nil)
        #expect(Self.match(currentCommand: "less", command: "zsh", name: "pi", title: "what pi does") == nil)
        #expect(Self.match(currentCommand: "pipeline", command: "pipeline --pi", name: "pi", title: "pi") == nil)
    }

    /// The program goes first: a first prompt can name another agent.
    @Test func aPromptCanNameAnotherAgent() {
        #expect(Self.match(command: "pi ask claude to review it", name: "1", title: "pi ask claude to review it") == "pi")
        #expect(Self.match(command: "claude compare it with pi and codex", name: "1") == "claude")
        #expect(Self.match(currentCommand: "codex", command: "zsh", name: "claude-notes") == "codex")
    }

    /// etd's word: Pi as a node process shows "node", in a session named
    /// after another agent.
    @Test func etdSaysWhichAgentRuns() {
        #expect(Self.match(currentCommand: "node", command: "zsh", name: "work", verified: "pi") == "pi")
        #expect(Self.match(currentCommand: "node", command: "zsh", name: "claude-notes", verified: "pi") == "pi")
        // Its program still goes first.
        #expect(Self.match(currentCommand: "claude", command: "zsh", name: "w", verified: "pi") == "claude")
        // An agent this app has no profile of.
        #expect(Self.match(currentCommand: "zsh", command: "zsh", name: "w", verified: "later") == nil)
    }

    /// `pi "<prompt>"` (etd's profile): the prompt is a word, and its title.
    @Test func piStartsWithAPrompt() {
        #expect(AgentLaunch.command(agent: "pi", launch: ["pi"], prompt: "Fix the build") == ["pi", "Fix the build"])
        #expect(AgentLaunch.command(agent: "pi", launch: ["pi"], prompt: "update") == ["pi", " update"])
        #expect(!AgentLaunch.canSkipPermissions(agent: "pi"))
        #expect(AgentLaunch.prompt(in: "pi Fix the build", launch: ["pi"]) == "Fix the build")
        #expect(AgentLaunch.prompt(in: "pipeline Fix the build", launch: ["pi"]) == nil)
    }

    /// The other agents keep their words.
    @Test func theOthersAsBefore() {
        #expect(Self.match(currentCommand: "ssh", command: "ssh box", name: "agy2") == "antigravity")
        #expect(Self.match(currentCommand: "ssh", command: "ssh box", name: "claude-box") == "claude")
        #expect(Self.match(command: "zsh", name: "w", title: "Grok Build: fix") == "grok")
        #expect(Self.match(command: "npx @openai/codex", name: "w") == "codex")
        #expect(Self.match(currentCommand: "zsh", command: "zsh", name: "work", title: "~/src") == nil)
    }
}
