import SwiftUI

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
