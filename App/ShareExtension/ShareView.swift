import SwiftUI

/// The share sheet: the files, then the agents; or a machine and, if wanted,
/// a session on it. Links and text: an agent's prompt or a new Board task.
struct ShareView: View {
    @Bindable var model: ShareModel
    @State private var showAll = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(model.isText ? "Share text" : model.agents.isEmpty ? "Send to a machine" : "Send to an agent")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(model.phase == .queued ? "Done" : "Cancel") { model.close() }
                            .disabled(model.phase == .cancelling)
                    }
                    if model.phase == .picking {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(model.isText ? (model.textTarget == .board ? "Add" : "Type") : "Send") { model.send() }
                                .disabled(!model.canSend)
                        }
                    }
                }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Reading…")
        case .picking:
            picker
        case .sending:
            VStack(spacing: 12) {
                Text("Sending \(model.label) to \(model.machine?.name ?? "")…")
                if let fraction = model.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
            }
            .padding(32)
        case .cancelling:
            ProgressView("Cancelling…").padding(32)
        case .sent(let paths, let typed):
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                Text(typed ? "Sent. Its path is at the prompt of “\(model.agent?.title ?? model.session ?? "the session")”." : "Sent")
                    .multilineTextAlignment(.center)
                Text(paths).font(.caption.monospaced()).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(32)
        case .delivered(let message):
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                Text(message).multilineTextAlignment(.center)
            }
            .padding(32)
        case .queued:
            VStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.up.fill").font(.largeTitle).foregroundStyle(.tint)
                Text("Open E.T. to finish sending")
                    .font(.headline)
                Text("\(model.label) (\(bytes(model.totalBytes))) is too big to send from the share sheet. E.T. sends it to \(model.machine?.name ?? "the machine") when you open it.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(32)
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                Text(message).multilineTextAlignment(.center)
                Button("Try Again") { model.send() }
            }
            .padding(32)
        }
    }

    private var picker: some View {
        List {
            if model.isText {
                textChoices
            } else {
                filePicks
            }
        }
    }

    /// The text, editable, and where it goes.
    @ViewBuilder private var textChoices: some View {
        Section {
            TextEditor(text: $model.text)
                .font(.callout.monospaced())
                .frame(minHeight: 110, maxHeight: 220)
            if model.skipped > 0 {
                Text("\(model.skipped) item(s) couldn't be read and are skipped.").font(.caption).foregroundStyle(.secondary)
            }
        }
        Section {
            Picker("Send to", selection: $model.textTarget) {
                Text("An agent").tag(ShareModel.TextTarget.agent)
                Text("New Board task").tag(ShareModel.TextTarget.board)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
        }
        switch model.textTarget {
        case .board:
            Section {
                TextField("Title", text: $model.title)
            } header: {
                Text("Title")
            } footer: {
                if let board = model.boardMachine {
                    Text("A task for anyone, on the Board of \(board.name). The text is its description.")
                } else {
                    Text("Open E.T. once and connect, so it knows which machine has the Board.").foregroundStyle(.orange)
                }
            }
        case .agent:
            agentPicks
            if showAll || model.agents.isEmpty { machines }
        }
    }

    @ViewBuilder private var filePicks: some View {
        Section {
            ForEach(model.files, id: \.self) { file in
                Label(file.lastPathComponent, systemImage: "doc").lineLimit(1).truncationMode(.middle)
            }
            if model.skipped > 0 {
                Text("\(model.skipped) item(s) aren't files and are skipped.").font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("\(model.label) · \(bytes(model.totalBytes))")
        } footer: {
            if model.isLarge {
                Text("Large: E.T. sends it when you next open the app.")
            }
        }

        agentPicks
        if showAll || model.agents.isEmpty { machines }
    }

    @ViewBuilder private var agentPicks: some View {
        if !model.agents.isEmpty {
            Section {
                ForEach(model.agents) { agent in
                    choice(agent.title, detail: agent.place, selected: model.agent == agent) { model.pick(agent) }
                }
                if !showAll { Button("Another session or machine…") { withAnimation { showAll = true } } }
            } header: {
                Text("Agent")
            } footer: {
                if !showAll { sessionFooter }
            }
        }
    }

    @ViewBuilder private var sessionFooter: some View {
        if let gone = model.gone {
            Text("\(gone) does not run any more.").foregroundStyle(.orange)
        } else if let error = model.connectError {
            Text(error).foregroundStyle(.orange)
        } else if model.isText {
            Text("Typed at the prompt, without Enter: finish it and send it there.")
        } else {
            Text("In a session, the path is typed at the prompt (no Enter).")
        }
    }

    @ViewBuilder private var machines: some View {
        Section("Machine") {
            if model.machines.isEmpty {
                Text("Open E.T. once and connect, so it can list your machines here.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.machines) { machine in
                choice(machine.name, selected: model.machine == machine) { model.machine = machine }
            }
        }

        if let machine = model.machine {
            Section {
                if !model.isText {
                    choice("No session", detail: "Only ~/etd-downloads", selected: model.session == nil) { model.session = nil }
                }

                ForEach(model.sessions, id: \.name) { session in
                    choice(session.name, detail: session.title.isEmpty ? nil : session.title,
                           selected: model.session == session.name) { model.session = session.name }
                }
            } header: {
                HStack {
                    Text("Session on \(machine.name)")
                    if model.connecting { ProgressView().controlSize(.mini) }
                }
            } footer: {
                sessionFooter
            }
        }
    }

    private func choice(_ title: String, detail: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
