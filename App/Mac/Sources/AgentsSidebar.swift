import SwiftUI

/// The sidebar's Agents row (PLAN-agents): how many agents run, and the
/// fullest usage limit. A click opens the Agents window.
struct AgentsRow: View {
    @Environment(Agents.self) private var agents
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        PlaceRow(title: "Agents", systemImage: "person.2.wave.2", caption: caption) {
            openWindow(id: "agents")
        } trailing: {
            if let fullest { UsageMeter(limit: fullest, compact: true) }
        }
        .help("Every agent, its login and usage limits (⌘⇧A)")
    }

    private var caption: String {
        "\(agents.running.count) running"
    }

    /// The most used 5-hour limit of all accounts (Claude and Antigravity).
    private var fullest: Agents.Limit? {
        agents.accounts.compactMap { $0.limits.first(where: \.isFiveHour) }.max { $0.percent < $1.percent }
    }
}

/// Over a session's terminal, when Claude runs in it.
struct TerminalAgentStrip: View {
    @Environment(Agents.self) private var agents
    let ref: SessionRef

    var body: some View {
        if let agent = agents.agent(machine: ref.machine, mmSession: ref.name) {
            AgentStrip(agent: agent, machine: agents.machine(ref.machine), limits: agents.limits(machine: ref.machine, agent: agent.agent))
            Divider()
        }
    }
}
