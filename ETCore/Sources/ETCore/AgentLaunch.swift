import Foundation

/// The command that starts an agent at work: its launch command with the
/// first prompt, as each agent takes one.
public enum AgentLaunch {
    /// Agents that take a first prompt with an option; the others take it as
    /// a word (`claude "…"`, `codex "…"`, `grok "…"`).
    private static let option = ["gemini": "-i", "antigravity": "-i"]

    /// The option that starts an agent with every tool allowed, for the agents
    /// where E.T. offers that.
    private static let skip = ["antigravity": "--dangerously-skip-permissions"]

    /// The + sheet has a switch for it.
    public static func canSkipPermissions(agent: String) -> Bool { skip[agent] != nil }

    /// `agent`: the profile's id. With no prompt the agent waits for one.
    /// `skipPermissions` changes nothing for an agent without that option.
    public static func command(agent: String, launch: [String], prompt: String, skipPermissions: Bool = false) -> [String] {
        var launch = launch
        if skipPermissions, let option = skip[agent] { launch.append(option) }
        var prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.isEmpty { return launch }
        // One word can be a subcommand (`claude update`), and a dash starts an
        // option. A space before it makes it text for every agent.
        if prompt.hasPrefix("-") || !prompt.contains(where: \.isWhitespace) { prompt = " " + prompt }
        return launch + (option[agent].map { [$0] } ?? []) + [prompt]
    }

    /// The first prompt in a session's command line, one line: the title of
    /// an agent that sets none. Nil: the command has no prompt.
    public static func prompt(in command: String, launch: [String]) -> String? {
        guard let program = launch.first, Manymux.programName(command) == program else { return nil }
        // manymux shows the words with one space between them, and no quotes.
        let parts = command.split(separator: " ", maxSplits: launch.count, omittingEmptySubsequences: false)
        guard parts.count > launch.count, var rest = parts.last else { return nil }
        for option in skip.values where rest.hasPrefix(option + " ") { rest = rest.dropFirst(option.count + 1) }
        if rest.hasPrefix("-i ") { rest = rest.dropFirst(3) } else if rest.hasPrefix("-") { return nil }
        let words = rest.split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
