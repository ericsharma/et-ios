import struct EtLink.AgentProfile
import func EtLink.agentProfiles
import ETCore
import SwiftUI

/// "+" (docs/PLAN-focus.md §3.5): what a new agent must do, in which project,
/// and which agent. The project knows its machine and its folder.
struct StartSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: SessionController
    let agents: Agents?
    /// Picked by hand; nil: the one used last.
    @State private var pickedProject: String?
    @State private var pickedMachine: String?
    @State private var showAll = false
    @State private var starting = false
    @State private var error: String?
    @FocusState private var typing: Bool
    /// The agent of the last start.
    @AppStorage(StartSheet.agentKey) private var agent = "claude"

    static let agentKey = "start.agent"
    /// So many projects before "more".
    private static let few = 5

    private var store: ProjectStore { session.projects }
    private var dictation: Dictation { session.firstPrompt }
    private var answering: Set<String> { Set(session.machines.filter { $0.error == nil }.map(\.name)) }

    private var project: Project? {
        store.projects.first { $0.name == pickedProject }
            ?? store.projects.first { store.place(for: $0, answering: answering) != nil }
    }

    private var place: Project.Place? {
        guard let project else { return nil }
        return project.places.first { $0.machine == pickedMachine && answering.contains($0.machine) }
            ?? store.place(for: project, answering: answering)
    }

    /// The agents on the project's machine; all of them until it answers.
    private var profiles: [AgentProfile] {
        guard let place, let found = agents?.installed[place.machine] else { return agentProfiles() }
        return agentProfiles().filter { profile in found.contains { $0.id == profile.id && $0.version != nil } }
    }

    private var profile: AgentProfile? { profiles.first { $0.id == agent } ?? profiles.first }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DictationField(dictation: dictation, placeholder: "Say it or type it", typing: $typing)
                } header: {
                    HStack {
                        Text("What should it do?")
                        Spacer()
                        if !dictation.empty, !dictation.listening {
                            Button("Clear") { dictation.text = "" }.font(.caption).textCase(nil)
                        }
                    }
                }
                projectSection
                Section {
                    agentRow
                    machineRow
                }
                Section {
                    NavigationLink("Another machine, folder or command…") {
                        MmSpawnSheet(session: session, agents: agents, done: { dismiss() })
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("New agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if starting {
                        ProgressView()
                    } else {
                        Button("Start") { Task { await start() } }
                            .disabled(place == nil || profile == nil || dictation.stopping)
                    }
                }
            }
        }
        .startError($error)
        .dictation(dictation)
        // Again when the first machine answers, if none did.
        .task(id: answering.isEmpty) {
            async let refreshed: Void = session.refreshProjects()
            try? await Task.sleep(for: .seconds(2))
            keepProject()
            await refreshed
            keepProject()
        }
        .task(id: place?.machine) {
            if let machine = place?.machine { _ = await agents?.loadInstalled(on: machine) }
        }
    }

    // MARK: - Project

    /// The project on the screen stays the picked one, also when its machine
    /// goes away: the agent never starts in another one.
    private func keepProject() {
        if pickedProject == nil { pickedProject = project?.name }
    }

    private var projectSection: some View {
        Section("Project") {
            let all = store.projects
            let shown = showAll ? all : all.enumerated().filter { $0.offset < Self.few || $0.element.id == project?.id }.map(\.element)
            ForEach(shown) { row($0) }
            if all.isEmpty {
                HStack(spacing: 8) {
                    if store.loading { ProgressView() }
                    Text(store.loading ? "Looking for projects…" : "No git repository in a machine's home folder.")
                        .foregroundStyle(.secondary)
                }
            } else if shown.count < all.count {
                Button("\(all.count - shown.count) more") { withAnimation { showAll = true } }
            }
        }
    }

    private func row(_ item: Project) -> some View {
        let here = item.id == project?.id
        let place = here ? place : store.place(for: item, answering: answering)
        return Button {
            store.hold = true
            typing = false
            if pickedProject != item.name { pickedMachine = nil }
            pickedProject = item.name
        } label: {
            HStack(spacing: 10) {
                Image(systemName: here ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(here ? Theme.accent : .secondary)
                Text(item.name).fontWeight(here ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 8)
                Text(detail(item, place)).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .disabled(place == nil)
        .accessibilityAddTraits(here ? .isSelected : [])
    }

    /// "trigkey · 5m": where it starts, and when it was used last.
    private func detail(_ item: Project, _ place: Project.Place?) -> String {
        guard let place else {
            return "\(item.places.map { Nicknames.shared.machine($0.machine) }.formatted(.list(type: .or))) does not answer"
        }
        let age = item.used.map { " · " + Manymux.idleLabel(seconds: max(0, Int(Date().timeIntervalSince($0)))) }
        return Nicknames.shared.machine(place.machine) + (age ?? "")
    }

    // MARK: - Agent and machine

    @ViewBuilder private var agentRow: some View {
        if let profile {
            Picker(selection: Binding(get: { profile.id }, set: { agent = $0 })) {
                ForEach(profiles) { Text($0.name).tag($0.id) }
            } label: {
                HStack(spacing: 8) {
                    Text("Agent")
                    AgentMark(profile: profile)
                }
            }
        } else if let place {
            Text("\(Nicknames.shared.machine(place.machine)) has no agent.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var machineRow: some View {
        if let project, let place {
            let places = project.places.filter { answering.contains($0.machine) }
            if places.count > 1 {
                Picker("Machine", selection: Binding(get: { place.machine }, set: { pickedMachine = $0 })) {
                    ForEach(places, id: \.machine) { Text(Nicknames.shared.machine($0.machine)).tag($0.machine) }
                }
            } else {
                LabeledContent("Machine", value: Nicknames.shared.machine(place.machine))
            }
        }
    }

    // MARK: - Start

    /// While it listens, the dictation ends first. After an error the sheet
    /// stays, with the text.
    private func start() async {
        guard !starting else { return }
        starting = true
        defer { starting = false }
        guard let project, let place, let profile else { return }
        dictation.mention = profile.mention
        await dictation.finish()
        do {
            try await session.startMm(machine: place.machine, folder: place.folder,
                                      command: AgentLaunch.command(agent: profile.id, launch: profile.launch, prompt: dictation.text))
            store.didStart(project, on: place.machine)
            agent = profile.id
            dictation.text = ""
            dismiss()
        } catch {
            self.error = session.startFailed(error)
        }
    }
}

extension View {
    /// Why nothing started. The sheet stays, with everything in it.
    func startError(_ error: Binding<String?>) -> some View {
        alert("Couldn't start", isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}
