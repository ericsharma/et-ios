import Foundation

/// Which agent runs in a terminal session (PLAN-multi-agent M1), among the
/// profiles etd has (et-link's `agentProfiles`: there is no other list).
public enum AgentMatch {
    public struct Profile: Equatable, Sendable {
        public let id: String
        /// Its programs' names.
        public let processes: [String]

        public init(id: String, processes: [String]) {
            self.id = id
            self.processes = processes
        }
    }

    /// The shortest id or program name that is looked for in a session's
    /// name, title or command. A shorter one is a part of other words: "pi"
    /// of "pipeline", "Copilot" and "pip". Only its program, or etd, names it.
    public static let shortestWord = 3

    /// The profile whose program runs here or starts the command. Else the
    /// one that etd says runs there (`verified`: its process in the session,
    /// or the session's transcript). Else the first whose id or program is in
    /// the name, or whose id is in the command or title: a window that runs
    /// an agent over ssh shows "ssh" ("agy" sessions are named "agy", "agy2",
    /// …). The program goes first: a first prompt can name another agent.
    public static func index(in profiles: [Profile], currentCommand: String = "", command: String = "", name: String, title: String,
                             verified: String? = nil) -> Int? {
        let program = command.isEmpty ? "" : Manymux.programName(command)
        if let exact = profiles.firstIndex(where: { $0.processes.contains(currentCommand) || $0.processes.contains(program) }) {
            return exact
        }
        if let verified, let known = profiles.firstIndex(where: { $0.id == verified }) { return known }
        return profiles.firstIndex { profile in
            profile.processes.contains { $0.count >= shortestWord && name.lowercased().hasPrefix($0) }
                || profile.id.count >= shortestWord && (command.localizedCaseInsensitiveContains(profile.id)
                    || name.localizedCaseInsensitiveContains(profile.id)
                    || title.localizedCaseInsensitiveContains(profile.id))
        }
    }
}
