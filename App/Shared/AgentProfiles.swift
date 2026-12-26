import ETCore
import EtLink
import SwiftUI

// PLAN-multi-agent M1: which profile a session runs, and its mark. The
// profiles and the installed agents come from etd (et-link §4.1).

extension AgentProfile: Identifiable {}
extension AgentOnMachine: Identifiable {}

extension AgentProfile {
    static func profile(id: String) -> AgentProfile? {
        agentProfiles().first { $0.id == id }
    }

    /// The profile whose program runs here or starts the command. Else the
    /// first whose id or program is in the name, or whose id is in the command
    /// or title. A window that runs an agent over ssh shows "ssh", so the name
    /// and title matter too. ("agy" sessions are named "agy", "agy2", …) The
    /// program goes first: a first prompt can name another agent.
    static func matching(currentCommand: String = "", command: String = "", name: String, title: String) -> AgentProfile? {
        let program = command.isEmpty ? "" : Manymux.programName(command)
        let profiles = agentProfiles()
        return profiles.first { $0.processes.contains(currentCommand) || $0.processes.contains(program) } ?? profiles.first { profile in
            profile.processes.contains { name.lowercased().hasPrefix($0) }
                || command.localizedCaseInsensitiveContains(profile.id)
                || name.localizedCaseInsensitiveContains(profile.id)
                || title.localizedCaseInsensitiveContains(profile.id)
        }
    }

    /// What a session's terminal says. A program that sets no title shows its
    /// command line there; an agent's says what it must do.
    static func title(terminal: String, command: String) -> String {
        guard terminal == command,
              let prompt = agentProfiles().lazy.compactMap({ AgentLaunch.prompt(in: command, launch: $0.launch) }).first
        else { return Manymux.cleanTitle(terminal) }
        return prompt
    }

    /// "Claude" for "Claude Code", "Gemini" for "Gemini CLI".
    var shortName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    /// "Grok" for "grok"; an id with no profile, capitalized.
    static func shortName(id: String) -> String {
        profile(id: id)?.shortName ?? id.capitalized
    }

    /// etd's Logbook records its transcripts: Claude's, and since etd
    /// 0.0.46 (Board #289) the other built-in agents'. A profile the owner
    /// added has none.
    var recordsTranscript: Bool { Self.recorded.contains(id) }
    private static let recorded: Set<String> = ["claude", "codex", "gemini", "grok", "antigravity"]

    /// Catppuccin Mocha (D8); a user profile's mark is on overlay.
    var accentColor: Color {
        switch accent {
        case "peach": Color(red: 0xFA / 255, green: 0xB3 / 255, blue: 0x87 / 255)
        case "green": Color(red: 0xA6 / 255, green: 0xE3 / 255, blue: 0xA1 / 255)
        case "blue": Color(red: 0x89 / 255, green: 0xB4 / 255, blue: 0xFA / 255)
        case "mauve": Color(red: 0xCB / 255, green: 0xA6 / 255, blue: 0xF7 / 255)
        case "teal": Color(red: 0x94 / 255, green: 0xE2 / 255, blue: 0xD5 / 255)
        default: Color(red: 0x6C / 255, green: 0x70 / 255, blue: 0x86 / 255)
        }
    }
}

/// An agent's one letter on its accent color (D8: no vendor logos).
struct AgentMark: View {
    let profile: AgentProfile
    var size: CGFloat = 16

    var body: some View {
        Text(profile.mark)
            .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
            .foregroundStyle(Color(red: 0x1E / 255, green: 0x1E / 255, blue: 0x2E / 255))
            .frame(width: size, height: size)
            .background(profile.accentColor, in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityLabel(profile.name)
            .help(profile.name)
    }
}
