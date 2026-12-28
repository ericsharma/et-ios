import struct EtLink.AgentProfile
import func EtLink.agentProfiles
import ETCore
import SwiftUI

/// "+" (docs/PLAN-focus.md §3.5): what a new agent must do, in which project,
/// and which agent. The project knows its machine and its folder.
struct StartSheet: View {
    @Environment(\.dismiss) private var dismiss
    let desk: any AgentDesk
    let agents: Agents?
    /// What it must do. The words stay when the sheet closes, until an agent
    /// starts with them.
    let prompt: Dictation
    /// The machine of the session on the screen: the other form proposes it.
    let machine: String?
    #if os(macOS)
    /// It shows the other form.
    @Binding var other: Bool
    #endif
    /// It runs, on this machine and with this name.
    let opened: (String, String) -> Void
    /// Picked by hand; nil: the one used last.
    @State private var pickedProject: String?
    @State private var pickedMachine: String?
    @State private var showAll = false
    @State private var starting = false
    @State private var error: String?
    @FocusState private var typing: Bool
    /// The agent of the last start.
    @AppStorage(StartSheet.agentKey) private var agent = "claude"
    @AppStorage(SkipPermissionsToggle.key) private var asking = ""
    /// Pi runs managed, with no terminal: the owner's choice for this start
    /// only (plans/012).
    @State private var managed = false
    /// The project's own .pi settings and extensions load (managed only).
    @State private var trustProject = false

    static let agentKey = "start.agent"
    /// So many projects before "more".
    private static let few = 5
    #if os(iOS)
    private static let mark = Theme.accent
    #else
    /// As in the other form.
    private static let mark = Color.accentColor
    /// It showed this form first: words in it are for an agent.
    @State private var wasHere = false
    #endif

    private var store: ProjectStore { desk.projects }
    private var answering: Set<String> { Set(desk.machines.filter { $0.error == nil }.map(\.name)) }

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
        sheet
            .startError($error)
            .dictation(prompt)
            // Again when the first machine answers, if none did.
            .task(id: answering.isEmpty) {
                async let refreshed: Void = desk.refreshProjects()
                try? await Task.sleep(for: .seconds(2))
                keepProject()
                await refreshed
                keepProject()
            }
            .task(id: place?.machine) {
                if let machine = place?.machine {
                    _ = await agents?.loadInstalled(on: machine)
                    await desk.feed.live.reload(machine)
                }
            }
    }

    /// Where the project's machine stands on managed Pi; nil: its etd has
    /// none, and the choice is not shown.
    private var managedInfo: Live.Managed? {
        guard profile?.id == "pi", let place else { return nil }
        return desk.feed.live.managed(on: place.machine)
    }

    /// It starts managed: chosen, and the machine can.
    private var startsManaged: Bool { managed && managedInfo?.ready == true }

    #if os(iOS)
    private var sheet: some View {
        NavigationStack {
            form {
                NavigationLink(Self.otherTitle) {
                    SpawnSheet(desk: desk, agents: agents, prompt: prompt, first: machine, forWords: true, opened: opened) { dismiss() }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("New agent")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
    #else
    private var sheet: some View {
        Group {
            if other {
                SpawnSheet(desk: desk, agents: agents, prompt: prompt, first: machine, forWords: wasHere, opened: opened) { dismiss() } back: { other = false }
            } else {
                form { Button(Self.otherTitle) { other = true }.buttonStyle(.link) }
                    .formStyle(.grouped)
                    .onAppear { wasHere = true }
            }
        }
        .frame(width: 460)
        // The rest scrolls: a sheet must fit on a small screen.
        .frame(maxHeight: 760)
    }
    #endif

    private static let otherTitle = "Another machine, folder or command…"

    private func form(@ViewBuilder other: () -> some View) -> some View {
        Form {
            Section {
                DictationField(dictation: prompt, placeholder: "Say it or type it", typing: $typing) { Task { await start() } }
                    #if os(macOS)
                    .takesKeys($typing)
                    #endif
            } header: {
                HStack {
                    Text("What should it do?")
                    Spacer()
                    if !prompt.empty, !prompt.listening {
                        Button("Clear") { prompt.text = "" }.font(.caption).textCase(nil).buttonStyle(.borderless)
                    }
                }
            }
            projectSection
            Section {
                agentRow
                if let profile, !startsManaged { SkipPermissionsToggle(agent: profile.id) }
                machineRow
            }
            if let managedInfo { managedSection(managedInfo) }
            Section { other() }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if starting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Start") { Task { await start() } }
                        .disabled(place == nil || profile == nil || prompt.stopping)
                }
            }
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
                    if store.loading { ProgressView().controlSize(.small) }
                    Text(store.loading ? "Looking for projects…" : "No git repository in a machine's home folder.")
                        .foregroundStyle(.secondary)
                }
            } else if shown.count < all.count {
                Button("\(all.count - shown.count) more") { withAnimation { showAll = true } }
                    #if os(macOS)
                    .buttonStyle(.link)
                    #endif
            }
        }
    }

    private func row(_ item: Project) -> some View {
        let here = item.id == project?.id
        let place = here ? place : store.place(for: item, answering: answering)
        return Button {
            store.hold = true
            #if os(iOS)
            typing = false
            #endif
            if pickedProject != item.name { pickedMachine = nil }
            pickedProject = item.name
        } label: {
            HStack(spacing: 10) {
                Image(systemName: here ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(here ? Self.mark : .secondary)
                Text(item.name).fontWeight(here ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 8)
                Text(detail(item, place)).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        #if os(iOS)
        .tint(.primary)
        #else
        .buttonStyle(.plain)
        #endif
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

    // MARK: - Managed Pi (plans/012)

    /// In a terminal, as always, or managed: the owner picks it each time.
    private func managedSection(_ info: Live.Managed) -> some View {
        Section {
            Picker("Run Pi", selection: $managed) {
                Text("In a terminal").tag(false)
                Text("Managed, no terminal").tag(true)
            }
            .disabled(!info.ready)
            if managed, info.ready {
                Toggle(isOn: $trustProject) {
                    Text("Load the project's Pi settings")
                    Text("Its .pi extensions run as programs on \(Nicknames.shared.machine(place?.machine ?? "")).")
                }
            }
        } footer: {
            if let why = info.whyNot(on: Nicknames.shared.machine(place?.machine ?? "")) {
                Text(why)
            } else if managed {
                Text("etd runs Pi without a terminal, with your Pi login on \(Nicknames.shared.machine(place?.machine ?? "")): the app gets model names only. Its page is all there is: choose the model, fork and answer there. Leave the message empty to choose a model first.")
            } else {
                Text("Managed: etd runs Pi without a terminal, and the app can choose its model and fork it.")
            }
        }
    }

    // MARK: - Start

    /// While it listens, the dictation ends first. After an error the sheet
    /// stays, with the text.
    private func start() async {
        guard !starting, !prompt.stopping, let project, let place, let profile else { return }
        starting = true
        defer { starting = false }
        prompt.mention = profile.mention
        await prompt.finish()
        if startsManaged {
            switch await desk.startManaged(on: place.machine, folder: place.folder, prompt: prompt.text, trustProject: trustProject) {
            case .success(let name):
                opened(place.machine, name)
                store.didStart(project, on: place.machine)
                agent = profile.id
                prompt.text = ""
                dismiss()
            case .failure(let error):
                self.error = desk.startFailed(error, prompt)
            }
            return
        }
        do {
            let command = AgentLaunch.command(agent: profile.id, launch: profile.launch, prompt: prompt.text,
                                              skipPermissions: SkipPermissionsToggle.skips(profile.id, asking: asking))
            let name = try await desk.start(on: place.machine, folder: place.folder, command: command, name: nil)
            opened(place.machine, name)
            store.didStart(project, on: place.machine)
            agent = profile.id
            prompt.text = ""
            dismiss()
        } catch {
            self.error = desk.startFailed(error, prompt)
        }
    }
}

/// "Another machine, folder or command…" in the + sheet: a machine, then
/// Shell / an installed agent / a command, a folder and a name
/// (PLAN-multi-agent §4.2).
struct SpawnSheet: View {
    let desk: any AgentDesk
    let agents: Agents?
    let prompt: Dictation
    /// The machine it proposes.
    let first: String?
    /// Words that are there already are for an agent: it proposes one.
    let forWords: Bool
    let opened: (String, String) -> Void
    /// Closes the + sheet.
    let close: () -> Void
    #if os(macOS)
    /// To an agent in a project.
    let back: () -> Void
    #endif
    @State private var machine = ""
    @State private var choice: SpawnChoice = .shell
    @State private var command = ""
    @State private var folder = ""
    @State private var name = ""
    @State private var starting = false
    @State private var error: String?
    @FocusState private var typing: Bool
    @AppStorage(StartSheet.agentKey) private var agent = "claude"
    @AppStorage(SkipPermissionsToggle.key) private var asking = ""

    private var arguments: [String] {
        guard case .agent(let id) = choice else { return choice.launch ?? Manymux.splitCommand(command) }
        return AgentLaunch.command(agent: id, launch: choice.launch ?? [], prompt: prompt.text,
                                   skipPermissions: SkipPermissionsToggle.skips(id, asking: asking))
    }

    var body: some View {
        Form {
            machines
            Section("Run") {
                SpawnChoices(agents: agents, machine: machine, choice: $choice)
                if case .agent(let id) = choice { SkipPermissionsToggle(agent: id) }
                if choice == .command { line("Command", "e.g. htop", $command) }
            }
            if case .agent = choice {
                Section("What should it do?") {
                    DictationField(dictation: prompt, placeholder: "Say it or type it", typing: $typing) { Task { await start() } }
                }
            }
            #if os(iOS)
            Section {
                line("Folder", "e.g. ~/notes", $folder)
                line("Name", "optional", $name)
            } footer: {
                Text("Without a folder it starts in the home folder. Without a name, manymux names it after the command.")
            }
            #else
            Section {
                line("Folder", "home folder, or e.g. ~/notes", $folder)
                line("Name", "after the command", $name)
            }
            Section { Button("An agent in a project…", action: back).buttonStyle(.link) }
            #endif
        }
        #if os(iOS)
        .navigationTitle("New session")
        .navigationBarTitleDisplayMode(.inline)
        #else
        .formStyle(.grouped)
        #endif
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
            #endif
            ToolbarItem(placement: .confirmationAction) {
                if starting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Start") { Task { await start() } }
                        .disabled(machine.isEmpty || prompt.stopping || (choice == .command && arguments.isEmpty))
                }
            }
        }
        .startError($error)
        .onAppear {
            guard machine.isEmpty else { return }
            machine = first ?? desk.machines.first?.name ?? ""
            if forWords, !prompt.empty || prompt.listening { choice = .agent(agent) }
        }
    }

    private var machines: some View {
        #if os(iOS)
        Section("Machine") { machinePicker.pickerStyle(.inline).labelsHidden() }
        #else
        machinePicker
        #endif
    }

    private var machinePicker: some View {
        Picker("Machine", selection: $machine) {
            ForEach(desk.machines) { Text(Nicknames.shared.machine($0.name)).tag($0.name) }
        }
    }

    /// A command, a path or a name.
    private func line(_ title: String, _ hint: String, _ text: Binding<String>) -> some View {
        #if os(iOS)
        TextField("\(title), \(hint)", text: text)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .font(.body.monospaced())
        #else
        TextField(text: text, prompt: Text(hint)) { Text(title).font(.body) }.font(.body.monospaced())
        #endif
    }

    private func start() async {
        guard !starting, !prompt.stopping else { return }
        starting = true
        defer { starting = false }
        await prompt.finish()
        let name = name.trimmingCharacters(in: .whitespaces)
        do {
            let started = try await desk.start(on: machine, folder: desk.folder(folder, on: machine), command: arguments,
                                               name: name.isEmpty ? nil : name)
            opened(machine, started)
            if case .agent = choice { prompt.text = "" }
            close()
        } catch {
            self.error = desk.startFailed(error, prompt)
        }
    }
}

/// For an agent that can run every tool without asking (Antigravity CLI's
/// `--dangerously-skip-permissions`): on, until it is turned off here. This
/// device keeps it for each agent.
struct SkipPermissionsToggle: View {
    let agent: String
    /// The agents where it is off, with a space between them.
    @AppStorage(Self.key) private var asking = ""

    static let key = "start.askPermissions"

    static func skips(_ agent: String, asking: String) -> Bool {
        !asking.split(separator: " ").contains { $0 == agent }
    }

    var body: some View {
        if AgentLaunch.canSkipPermissions(agent: agent) {
            Toggle(isOn: Binding(get: { Self.skips(agent, asking: asking) }, set: { on in
                let others = asking.split(separator: " ").map(String.init).filter { $0 != agent }
                asking = (others + (on ? [] : [agent])).joined(separator: " ")
            })) {
                Text("Skip permissions")
                Text("It runs every tool without asking.")
            }
        }
    }
}

extension View {
    /// Why nothing started. The sheet stays, with everything in it.
    func startError(_ error: Binding<String?>) -> some View {
        alert("Couldn't start", isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}.keyboardShortcut(.defaultAction)
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}
