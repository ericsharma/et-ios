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

    /// The profile whose program runs here or starts the command, else the
    /// one etd says runs there (`verified`), else one named in the session's
    /// words (AgentMatch). Pi only by its program or by etd: "pi" is in
    /// "pipeline" and "Copilot".
    static func matching(currentCommand: String = "", command: String = "", name: String, title: String,
                         verified: String? = nil) -> AgentProfile? {
        let profiles = agentProfiles()
        return AgentMatch.index(in: profiles.map { AgentMatch.Profile(id: $0.id, processes: $0.processes) },
                                currentCommand: currentCommand, command: command, name: name, title: title, verified: verified)
            .map { profiles[$0] }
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


    /// Catppuccin Mocha (D8); a user profile's mark is on overlay.
    var accentColor: Color {
        switch accent {
        case "peach": Color(red: 0xFA / 255, green: 0xB3 / 255, blue: 0x87 / 255)
        case "green": Color(red: 0xA6 / 255, green: 0xE3 / 255, blue: 0xA1 / 255)
        case "blue": Color(red: 0x89 / 255, green: 0xB4 / 255, blue: 0xFA / 255)
        case "mauve": Color(red: 0xCB / 255, green: 0xA6 / 255, blue: 0xF7 / 255)
        case "teal": Color(red: 0x94 / 255, green: 0xE2 / 255, blue: 0xD5 / 255)
        case "lavender": Color(red: 0xB4 / 255, green: 0xBE / 255, blue: 0xFE / 255)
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
