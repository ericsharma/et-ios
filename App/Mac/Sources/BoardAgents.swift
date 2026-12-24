import SwiftUI

/// Every machine's agents on the Mac's Board. The iPhone and iPad have them
/// ranked on Home (docs/PLAN-focus.md); the Mac has no such list yet (D7).
struct BoardAgents: View {
    let board: BoardModel
    let agents: Agents?
    let open: (_ machine: String, _ name: String) -> Void

    var body: some View {
        if !board.agents.isEmpty || !unlisted.isEmpty {
            Section("Agents") {
                ForEach(board.agents) { agent in
                    BoardAgentButton(agent: agent, process: agents?.agent(machine: agent.machine, mmSession: agent.session), board: board) {
                        open(agent.machine, agent.session)
                    }
                }
                ForEach(unlisted) { agent in
                    Button { open(agent.machine, agent.mmSession) } label: { ProcessRow(agent: agent) }
                        .buttonStyle(.plain)
                        .copyMenu("\(agent.machine)/\(agent.mmSession)")
                }
            }
        }
    }

    /// Running agents the Board does not list (no Board hook, e.g. Codex).
    private var unlisted: [Agents.Agent] {
        guard let agents else { return [] }
        let listed = Set(board.agents.map(\.name))
        return agents.running.filter { !listed.contains("\($0.machine)/\($0.mmSession)") }
    }
}

private struct BoardAgentButton: View {
    let agent: BoardAgent
    let process: Agents.Agent?
    let board: BoardModel
    let open: () -> Void
    @State private var messaging = false

    var body: some View {
        Button(action: open) { BoardAgentRow(agent: agent, process: process) }
            .buttonStyle(.plain)
            .swipeActions {
                Button("Message", systemImage: "text.bubble") { messaging = true }.tint(.blue)
            }
            .contextMenu {
                Button("Open session", systemImage: "terminal", action: open)
                Button("Message", systemImage: "text.bubble") { messaging = true }
                Button("Copy name", systemImage: "doc.on.doc") { Clipboard.copy(agent.name) }
            }
            .sheet(isPresented: $messaging) {
                BoardComposeSheet(title: "To \(agent.name)") { text in
                    await board.tell(to: agent.name, task: nil, text: text)
                }
            }
    }
}

private struct BoardAgentRow: View {
    let agent: BoardAgent
    /// The same agent in its machine's process list: model and context.
    var process: Agents.Agent?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(agent.name).font(.body.monospaced())
                Spacer()
                Text(boardAgo(agent.seen)).font(.caption).foregroundStyle(.secondary)
            }
            let what = [agent.state, agent.project, process?.modelName, process?.contextText].compactMap { $0 }.filter { !$0.isEmpty }
            if !what.isEmpty {
                Text(what.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(agent.doing, id: \.id) { task in
                Text("#\(task.id) \(task.title)").font(.caption).lineLimit(1)
            }
        }
    }

    private var color: Color {
        switch agent.state {
        case "working": .green
        case "needs-you": .orange
        case "done": .blue
        default: .gray
        }
    }
}

/// A running agent the Board does not list, in the shape of its rows.
private struct ProcessRow: View {
    let agent: Agents.Agent

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(agent.status == "busy" ? .green : .gray).frame(width: 8, height: 8)
                Text("\(agent.machine)/\(agent.mmSession)").font(.body.monospaced())
                Spacer()
                if let profile = agent.profile { AgentMark(profile: profile, size: 14) }
            }
            let what = [agent.status, agent.modelName, agent.contextText, LogbookSession.tilde(agent.cwd)]
            Text(what.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
