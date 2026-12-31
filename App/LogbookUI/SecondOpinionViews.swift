import ETCore
import EtLink
import SwiftUI

// Second opinion (Board #352): a turn of a transcript, asked again of a
// different agent in a fresh session, and the two answers side by side.

/// What the Logbook needs to start a second opinion: the machines with
/// their agents and projects, a start, and where a new session shows.
@MainActor
struct OpinionDesk {
    /// Each machine, and whether it answers now.
    var machines: () -> [(name: String, answering: Bool)]
    /// The agents installed on a machine; nil: not known yet.
    var installed: (String) -> [String]?
    var refreshAgents: () async -> Void
    /// A project's folder on a machine; nil: the home folder.
    var folder: (_ project: String, _ machine: String) -> String?
    /// Starts `command` on a machine, in a folder: the new session's name.
    var start: (_ machine: String, _ folder: String?, _ command: [String]) async throws -> String
    /// Shows the new session.
    var open: (_ machine: String, _ name: String) -> Void
    /// Puts the text in the new session's input box, once it is ready.
    var paste: (_ text: String, _ name: String, _ machine: String) async -> Void
}

extension OpinionDesk {
    init(desk: any AgentDesk, agents: Agents?, open: @escaping (String, String) -> Void) {
        self.init(
            machines: { desk.machines.map { ($0.name, $0.error == nil && !$0.connecting) } },
            installed: { machine in agents?.installed[machine].map { list in list.filter { $0.version != nil }.map(\.id) } },
            refreshAgents: { if agents?.installed.isEmpty ?? false { await agents?.refresh() } },
            folder: { project, machine in
                desk.projects.projects.first { $0.name == project }?.places.first { $0.machine == machine }?.folder
            },
            start: { machine, folder, command in try await desk.start(on: machine, folder: folder, command: command, name: nil) },
            open: open,
            paste: { text, name, machine in await OpinionTyping.type(text, into: name, on: machine, desk: desk) })
    }
}

extension EnvironmentValues {
    @Entry var opinionDesk: OpinionDesk? = nil
}

/// The turn whose answer is in question, and the turns loaded around it.
struct OpinionRequest: Identifiable {
    let key: LogbookKey
    let turn: String
    let turns: [Transcript.Turn]
    let firstAgent: String
    let project: String?
    var id: String { key.id + "#" + turn }
}

/// Second Opinion…: which turns go, with or without the first agent's
/// answer, to which agent on which machine; then exactly the text, to edit.
/// Open starts a fresh session there and puts the text in its input box,
/// unsent. Cancel leaves everything as it was.
struct SecondOpinionSheet: View {
    let request: OpinionRequest
    let logbook: Logbook
    let opinions: OpinionDesk
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String>
    @State private var includeAnswer = false
    @State private var machine: String?
    @State private var agent: String?
    @State private var text = ""
    /// The text as the choices made it: the owner's edits are kept apart.
    @State private var composed = ""
    @State private var starting = false
    @State private var error: String?

    init(request: OpinionRequest, logbook: Logbook, opinions: OpinionDesk) {
        self.request = request
        self.logbook = logbook
        self.opinions = opinions
        _picked = State(initialValue: [request.turn])
    }

    private var turns: [Transcript.Turn] { request.turns.filter { $0.id != Transcript.leadingTurnID && !$0.note } }
    private var firstName: String { AgentProfile.shortName(id: request.firstAgent) }
    private var edited: Bool { text != composed }

    private func answering(_ machine: String) -> Bool {
        opinions.machines().contains { $0.name == machine && $0.answering }
    }

    /// The agents a machine has, but the first one; all known ones until it
    /// says.
    private func agents(on machine: String) -> [String] {
        let installed = opinions.installed(machine) ?? agentProfiles().map(\.id)
        return SecondOpinion.agents(installed: installed, first: request.firstAgent)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(turns) { turn in
                        Toggle(isOn: Binding(get: { picked.contains(turn.id) }, set: { on in
                            if on { picked.insert(turn.id) } else { picked.remove(turn.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(turn.prompt.isEmpty ? "(no prompt)" : turn.prompt).lineLimit(2)
                                if !turn.reply.isEmpty {
                                    Text(turn.reply).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        .disabled(turn.id == request.turn)
                    }
                } header: {
                    Text("Turns to share")
                } footer: {
                    Text("The question is the turn you picked. Turns before it go as context.")
                }
                Section {
                    Toggle("Include \(firstName)'s answer", isOn: $includeAnswer)
                } footer: {
                    Text(includeAnswer ? "The second agent sees \(firstName)'s answer, and the turns after the question."
                                       : "The second agent answers on its own: \(firstName)'s answer and the turns after it stay out.")
                }
                Section("Ask") {
                    Picker("Machine", selection: $machine) {
                        ForEach(opinions.machines(), id: \.name) { machine in
                            Text(Nicknames.shared.machine(machine.name) + (answering(machine.name) ? "" : " (asleep)"))
                                .tag(Optional(machine.name))
                        }
                    }
                    if let machine {
                        let list = agents(on: machine)
                        if let why = SecondOpinion.whyNot(answering: answering(machine), agents: list, machine: Nicknames.shared.machine(machine)) {
                            Text(why).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Picker("Agent", selection: $agent) {
                                ForEach(list, id: \.self) { Text(AgentProfile.profile(id: $0)?.name ?? $0).tag(Optional($0)) }
                            }
                        }
                    }
                }
                Section {
                    TextEditor(text: $text)
                        .font(.footnote.monospaced())
                        .frame(minHeight: 220)
                    if edited {
                        Button("Use the Choices Above Again") { compose(force: true) }
                    }
                } header: {
                    Text("Exactly what is shared")
                } footer: {
                    Text("\(text.count) characters. Open starts a new session and puts this in its input box: you send it there. \(firstName)'s conversation stays as it is.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Second Opinion")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if starting {
                        ProgressView()
                    } else {
                        Button("Open") { Task { await start() } }
                            .disabled(!canStart)
                    }
                }
            }
            .onChange(of: picked) { compose() }
            .onChange(of: includeAnswer) { compose() }
            .onChange(of: machine) { _, machine in
                guard let machine else { return }
                let list = agents(on: machine)
                if !list.contains(agent ?? "") { agent = list.first }
            }
            .task {
                compose(force: true)
                await opinions.refreshAgents()
                // The first agent's machine if it has another agent, else the
                // first that answers and has one.
                let candidates = [request.key.machine] + opinions.machines().map(\.name)
                machine = candidates.first { answering($0) && !agents(on: $0).isEmpty } ?? request.key.machine
                agent = machine.flatMap { agents(on: $0).first }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 620)
        #endif
    }

    private var canStart: Bool {
        guard let machine, let agent, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return answering(machine) && agents(on: machine).contains(agent)
    }

    /// The text from the choices; the owner's edits stay unless `force`.
    private func compose(force: Bool = false) {
        let chosen = request.turns.filter { picked.contains($0.id) }
        let next = SecondOpinion.prompt(turns: chosen, question: request.turn, includeAnswer: includeAnswer, firstAgent: firstName,
                                        project: request.project)
        if force || !edited { text = next }
        composed = next
    }

    /// A start that fails keeps the sheet with the text, and links nothing.
    private func start() async {
        guard canStart, let machine, let agent, let profile = AgentProfile.profile(id: agent) else { return }
        starting = true
        defer { starting = false }
        error = nil
        let folder = request.project.flatMap { opinions.folder($0, machine) }
        do {
            let command = AgentLaunch.command(agent: profile.id, launch: profile.launch, prompt: "")
            let name = try await opinions.start(machine, folder, command)
            logbook.addOpinion(SecondOpinion.Link(source: request.key.id, turn: request.turn, firstAgent: request.firstAgent, agent: agent,
                                                  machine: machine, session: name, started: .now, includedAnswer: includeAnswer))
            let (text, paste) = (self.text, opinions.paste)
            opinions.open(machine, name)
            dismiss()
            Task { await paste(text, name, machine) }
        } catch {
            self.error = "Nothing started: " + ((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }
}

/// Puts the text in a new agent's input box once it is ready: at the
/// session's own size (nothing resizes), as a paste, without Return.
enum OpinionTyping {
    @MainActor static func type(_ text: String, into name: String, on machine: String, desk: any AgentDesk) async {
        let started = Date.now
        let where_ = "\(name) on \(Nicknames.shared.machine(machine))"
        do {
            let host = try desk.direct(machine)
            var size: (cols: Int, rows: Int)?
            while size == nil {
                try await Task.sleep(for: .milliseconds(700))
                guard let info = try await host.mmList(machine: nil).first(where: { $0.name == name }) else {
                    desk.flash("\(where_) ended before the question went in.")
                    return
                }
                if SecondOpinion.ready(sinceStart: Date.now.timeIntervalSince(started), idle: Double(info.idleSecs)) {
                    size = (info.cols, info.rows)
                }
            }
            guard let size else { return }
            let attachment = try await host.mmAttach(machine: nil, name: name, cols: size.cols, rows: size.rows, history: 0, readOnly: false)
            do {
                try await attachment.write(BracketedPaste.wrap(text))
            } catch {
                await attachment.detach()
                throw error
            }
            await attachment.detach()
            desk.flash("The question waits in \(where_)'s input: read it, then send it there.")
        } catch is CancellationError {
        } catch {
            Clipboard.copy(text)
            desk.flash("The question did not go into \(where_): \((error as? LocalizedError)?.errorDescription ?? String(describing: error)). It is on the clipboard.")
        }
    }
}

/// Under a turn: each second opinion on it; a tap compares the answers.
struct OpinionLinks: View {
    let links: [SecondOpinion.Link]
    let compare: (SecondOpinion.Link) -> Void

    var body: some View {
        ForEach(links) { link in
            Button { compare(link) } label: {
                Label("Second opinion: \(AgentProfile.shortName(id: link.agent)) on \(Nicknames.shared.machine(link.machine)) · \(word(link))",
                      systemImage: "person.2")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
        }
    }

    private func word(_ link: SecondOpinion.Link) -> String {
        switch link.state() {
        case .answered: "Compare"
        case .waiting: "waits to be sent"
        case .unanswered: "no answer"
        }
    }
}

/// The two answers: on an iPhone one at a time, with a switch; on an iPad
/// and the Mac side by side.
struct SecondOpinionCompare: View {
    let link: SecondOpinion.Link
    let logbook: Logbook
    /// Both transcripts' turns as they are (DEBUG): nothing is loaded.
    var preloaded: (source: [Transcript.Turn], target: [Transcript.Turn])?
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var source: LogbookTranscript?
    @State private var target: LogbookTranscript?
    @State private var second = false

    private var sideBySide: Bool {
        #if os(iOS)
        sizeClass == .regular
        #else
        true
        #endif
    }

    private var firstName: String { AgentProfile.shortName(id: link.firstAgent) }
    private var secondName: String { AgentProfile.shortName(id: link.agent) }

    private var answers: (first: String?, second: String?) {
        SecondOpinion.answers(source: preloaded?.source ?? source?.turns ?? [], turn: link.turn,
                              target: preloaded?.target ?? target?.turns ?? [])
    }

    var body: some View {
        NavigationStack {
            Group {
                if sideBySide {
                    HStack(alignment: .top, spacing: 0) {
                        column(first: true)
                        Divider()
                        column(first: false)
                    }
                } else {
                    VStack(spacing: 0) {
                        Picker("Answer", selection: $second) {
                            Text(firstName).tag(false)
                            Text(secondName).tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        column(first: !second)
                    }
                }
            }
            .navigationTitle("Second Opinion")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 820, minHeight: 560)
        #endif
        .task {
            guard preloaded == nil else { return }
            source = await load(link.source, turn: link.turn)
        }
        .task(id: link.state()) {
            guard preloaded == nil, case .answered(let key) = link.state() else { return }
            target = await load(key, turn: nil)
        }
    }

    private func column(first: Bool) -> some View {
        let name = first ? firstName : secondName
        let machine = first ? (LogbookKey(id: link.source)?.machine ?? "") : link.machine
        let text = first ? answers.first : answers.second
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(name) on \(Nicknames.shared.machine(machine))").font(.headline)
                    Spacer()
                    if let key = first ? LogbookKey(id: link.source) : link.target.flatMap(LogbookKey.init(id:)) {
                        Button("Transcript") {
                            dismiss()
                            logbook.open(key)
                        }
                        .font(.caption)
                    }
                }
                if !first {
                    Text(link.includedAnswer ? "It saw \(firstName)'s answer." : "It did not see \(firstName)'s answer.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let text {
                    MarkdownView(blocks: Markdown.blocks(text)).textSelection(.enabled)
                } else {
                    Text(empty(first: first)).foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func empty(first: Bool) -> String {
        if first { return source == nil && preloaded == nil ? "Loading…" : "This answer is not in the Logbook any more." }
        switch link.state() {
        case .waiting: return "The question waits in \(link.session)'s input box on \(Nicknames.shared.machine(link.machine)). Send it there; the answer shows here."
        case .unanswered: return "No answer: the question was not sent within a day."
        case .answered: return target == nil && preloaded == nil ? "Loading…" : "No answer yet."
        }
    }

    /// A transcript, loaded back until it has `turn`.
    private func load(_ id: String, turn: String?) async -> LogbookTranscript? {
        guard let key = LogbookKey(id: id) else { return nil }
        let transcript = logbook.transcript(key)
        transcript.start(size: logbook.session(key)?.bytes ?? 0)
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            if transcript.loading || transcript.loadingEarlier { continue }
            guard let turn else { break }
            if transcript.turns.contains(where: { $0.id == turn }) || !transcript.isPartial { break }
            transcript.loadEarlier()
        }
        return transcript
    }
}

#if DEBUG
/// `--second-opinion <turns.json> [compare]` (debug builds): Second
/// Opinion on Codex's first turn of etd's transcript fixture, with mac-mini
/// answering (Claude Code, Codex, Gemini CLI), gmktec asleep and trigkey
/// with Codex only; Open says that nothing starts. `asleep`: mac-mini is
/// asleep too. `compare`: Codex's answer beside Gemini CLI's, from the same
/// file.
struct DebugSecondOpinion: View {
    let codex: [Transcript.Turn]
    let gemini: [Transcript.Turn]
    let compare: Bool
    let asleep: Bool
    @State private var logbook = Logbook(archive: { nil }, hosts: { [:] }, log: { _ in })

    init?(_ arguments: [String]) {
        guard let at = arguments.firstIndex(of: "--second-opinion"), arguments.indices.contains(at + 1),
              let data = FileManager.default.contents(atPath: arguments[at + 1]),
              let shared = try? JSONDecoder().decode([String: [SharedTurn]].self, from: data),
              let codex = shared["codex"], let gemini = shared["gemini"] else { return nil }
        self.codex = codex.map(Transcript.Turn.init)
        self.gemini = gemini.map(Transcript.Turn.init)
        compare = arguments.indices.contains(at + 2) && arguments[at + 2] == "compare"
        asleep = arguments.indices.contains(at + 2) && arguments[at + 2] == "asleep"
    }

    var body: some View {
        if compare {
            SecondOpinionCompare(link: SecondOpinion.Link(source: "mac-mini/codex-1", turn: codex[0].id, firstAgent: "codex", agent: "gemini",
                                                          machine: "gmktec", session: "gemini-2", started: .now, target: "gmktec/g1",
                                                          includedAnswer: false),
                                 logbook: logbook, preloaded: (codex, gemini))
        } else {
            SecondOpinionSheet(request: OpinionRequest(key: LogbookKey(machine: "mac-mini", sessionId: "codex-1"), turn: codex[0].id,
                                                       turns: codex, firstAgent: "codex", project: "et-ios"),
                               logbook: logbook, opinions: OpinionDesk(
                                   machines: { [("mac-mini", !asleep), ("gmktec", false), ("trigkey", true)] },
                                   installed: { ["mac-mini": ["claude", "codex", "gemini"], "trigkey": ["codex"]][$0] ?? [] },
                                   refreshAgents: {}, folder: { _, _ in nil },
                                   start: { _, _, _ in throw HostError.other("A debug build starts nothing.") },
                                   open: { _, _ in }, paste: { _, _, _ in }))
        }
    }
}
#endif
