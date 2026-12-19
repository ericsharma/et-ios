import SwiftUI

/// Over a session's terminal when Claude runs in it; refreshes while shown.
struct SessionAgentStrip: View {
    let agents: Agents
    let machine: String
    let name: String

    var body: some View {
        VStack(spacing: 0) {
            if let agent = agents.agent(machine: machine, mmSession: name) {
                AgentStrip(agent: agent, machine: agents.machine(machine), limits: agents.limits(machine: machine, agent: agent.agent))
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task { await agents.watch() }
    }
}
